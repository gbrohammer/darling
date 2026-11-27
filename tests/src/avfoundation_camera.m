// CFLAGS: -framework Foundation -framework AVFoundation -framework CoreMedia -framework CoreVideo -framework CoreGraphics -framework ImageIO
// Copyright (C) 2026 Darling Developers
//
// Cameras through AVFoundation, as video calls use them (Chromium's and Microsoft Teams' capture code): the
// authorization, the devices and their formats, a discovery session, then a capture session with a video data
// output at a size the camera sends uncompressed and at one it sends as JPEG, into the pixel formats such
// applications ask for. Checks the frame count and rate, the size and pixel format of the frames and that
// they show something (not one flat colour). Needs a camera: without one it prints SKIP. With a path as the
// argument, a 1280x720 frame is saved there as PNG. Prints PASS/FAIL lines, then ALL PASSED or FAILED n.
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <ImageIO/ImageIO.h>
#include <stdio.h>

static int failures;
#define CHECK(cond, ...) do { if (cond) printf("PASS: "); else { printf("FAIL: "); failures++; } printf(__VA_ARGS__); printf("\n"); } while (0)

static NSString *fourcc(uint32_t v)
{
	return [NSString stringWithFormat: @"'%c%c%c%c'", (v >> 24) & 255, (v >> 16) & 255, (v >> 8) & 255, v & 255];
}

@interface Collector : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate>
@property int frames;
@property int width, height;
@property OSType format;
@property double spread;   // the spread of the first plane's bytes in the last frame
@property CMTime firstTime, lastTime;
@property (copy) NSString *savePath;
@end

@implementation Collector
- (void) captureOutput: (AVCaptureOutput *) output didOutputSampleBuffer: (CMSampleBufferRef) sampleBuffer
        fromConnection: (AVCaptureConnection *) connection {
	CVPixelBufferRef buffer = CMSampleBufferGetImageBuffer(sampleBuffer);
	CMTime time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer);
	if (self.frames == 0)
		self.firstTime = time;
	self.lastTime = time;
	self.frames++;
	self.width = (int) CVPixelBufferGetWidth(buffer);
	self.height = (int) CVPixelBufferGetHeight(buffer);
	self.format = CVPixelBufferGetPixelFormatType(buffer);
	CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
	const uint8_t *base = CVPixelBufferIsPlanar(buffer) ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0) : CVPixelBufferGetBaseAddress(buffer);
	size_t stride = CVPixelBufferIsPlanar(buffer) ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) : CVPixelBufferGetBytesPerRow(buffer);
	int low = 255, high = 0;
	for (int y = 0; y < self.height; y += 7) {
		for (size_t x = 0; x < stride && x < (size_t) self.width; x += 13) {
			int v = base[y * stride + x];
			low = MIN(low, v);
			high = MAX(high, v);
		}
	}
	self.spread = high - low;
	if (self.savePath && self.format == kCVPixelFormatType_32BGRA && self.frames == 20) {
		CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
		CGContextRef context = CGBitmapContextCreate((void *) base, self.width, self.height, 8, stride, space,
		                                             kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
		CGImageRef image = CGBitmapContextCreateImage(context);
		CGImageDestinationRef destination = CGImageDestinationCreateWithURL((CFURLRef) [NSURL fileURLWithPath: self.savePath],
		                                                                    CFSTR("public.png"), 1, NULL);
		CGImageDestinationAddImage(destination, image, NULL);
		printf("saved %s: %d\n", self.savePath.UTF8String, CGImageDestinationFinalize(destination));
		CFRelease(destination);
		CGImageRelease(image);
		CGContextRelease(context);
		CGColorSpaceRelease(space);
	}
	CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
}
@end

static AVCaptureDeviceFormat *formatOfSize(AVCaptureDevice *device, int width, int height)
{
	for (AVCaptureDeviceFormat *format in device.formats) {
		CMVideoDimensions d = CMVideoFormatDescriptionGetDimensions(format.formatDescription);
		if (d.width == width && d.height == height)
			return format;
	}
	return nil;
}

static void capture(AVCaptureDevice *device, int width, int height, OSType pixelFormat, NSString *savePath)
{
	AVCaptureDeviceFormat *format = formatOfSize(device, width, height);
	if (format == nil) {
		printf("(no %dx%d format)\n", width, height);
		return;
	}
	[device lockForConfiguration: NULL];
	device.activeFormat = format;
	device.activeVideoMinFrameDuration = CMTimeMake(1, 30);
	[device unlockForConfiguration];

	AVCaptureSession *session = [AVCaptureSession new];
	NSError *error = nil;
	AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice: device error: &error];
	CHECK(input != nil, "device input (%s)", error.description.UTF8String ?: "no error");
	[session addInput: input];
	AVCaptureVideoDataOutput *output = [AVCaptureVideoDataOutput new];
	output.videoSettings = @{(id) kCVPixelBufferPixelFormatTypeKey : @(pixelFormat)};
	Collector *collector = [Collector new];
	collector.savePath = savePath;
	dispatch_queue_t queue = dispatch_queue_create("frames", DISPATCH_QUEUE_SERIAL);
	[output setSampleBufferDelegate: collector queue: queue];
	CHECK([session canAddOutput: output], "can add the output");
	[session addOutput: output];
	CHECK([output connectionWithMediaType: AVMediaTypeVideo] != nil, "the output has a video connection");
	[session startRunning];
	CHECK(session.isRunning, "the session runs");
	[[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: 3]];
	[session stopRunning];
	dispatch_sync(queue, ^{});
	int frames = collector.frames;
	double seconds = CMTimeGetSeconds(CMTimeSubtract(collector.lastTime, collector.firstTime));
	double rate = frames > 1 && seconds > 0 ? (frames - 1) / seconds : 0;
	printf("%dx%d %s: %d frames, %.1f fps, frame %dx%d %s, spread %.0f\n", width, height, fourcc(pixelFormat).UTF8String,
	       frames, rate, collector.width, collector.height, fourcc(collector.format).UTF8String, collector.spread);
	CHECK(frames >= 30, "frames arrive at %dx%d %s (%d in 3 s)", width, height, fourcc(pixelFormat).UTF8String, frames);
	CHECK(rate > 15, "about 30 frames per second (%.1f)", rate);
	CHECK(collector.width == width && collector.height == height, "the frames are %dx%d", width, height);
	CHECK(collector.format == pixelFormat, "the frames are %s", fourcc(pixelFormat).UTF8String);
	CHECK(collector.spread > 20, "the frames show a picture (spread %.0f)", collector.spread);
	[output setSampleBufferDelegate: nil queue: NULL];
}

int main(int argc, char **argv)
{
	setvbuf(stdout, NULL, _IONBF, 0);
	@autoreleasepool {
		AVAuthorizationStatus status = [AVCaptureDevice authorizationStatusForMediaType: AVMediaTypeVideo];
		CHECK(status == AVAuthorizationStatusAuthorized, "camera access is authorized (%ld)", (long) status);
		NSArray *devices = [AVCaptureDevice devicesWithMediaType: AVMediaTypeVideo];
		if ([devices count] == 0) {
			printf("SKIP: no camera\n");
			return 0;
		}
		for (AVCaptureDevice *device in devices) {
			printf("device %s\n  uniqueID %s\n  modelID %s\n  manufacturer %s\n  transport %s type %s position %ld connected %d\n",
			       device.localizedName.UTF8String, device.uniqueID.UTF8String, device.modelID.UTF8String,
			       device.manufacturer.UTF8String, fourcc(device.transportType).UTF8String, device.deviceType.UTF8String,
			       (long) device.position, device.connected);
			for (AVCaptureDeviceFormat *format in device.formats)
				printf("  %s\n", format.description.UTF8String);
			printf("  active %s\n", device.activeFormat.description.UTF8String);
		}
		AVCaptureDevice *device = devices[0];
		CHECK(device.uniqueID.length > 0 && device.localizedName.length > 0, "the camera has an ID and a name");
		CHECK([device hasMediaType: AVMediaTypeVideo], "the camera has video");
		CHECK(device.formats.count > 0 && [device.formats containsObject: device.activeFormat], "formats, the active one among them");
		CHECK([AVCaptureDevice deviceWithUniqueID: device.uniqueID] == device, "deviceWithUniqueID: finds the same object");
		CHECK([AVCaptureDevice defaultDeviceWithMediaType: AVMediaTypeVideo] == device, "the default camera");
		AVCaptureDeviceDiscoverySession *discovery = [AVCaptureDeviceDiscoverySession
			discoverySessionWithDeviceTypes: @[AVCaptureDeviceTypeExternal, AVCaptureDeviceTypeBuiltInWideAngleCamera]
			                      mediaType: AVMediaTypeVideo position: AVCaptureDevicePositionUnspecified];
		CHECK([discovery.devices containsObject: device], "the discovery session finds the camera");

		NSString *save = argc > 1 ? [NSString stringWithUTF8String: argv[1]] : nil;
		capture(device, 640, 480, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil);
		capture(device, 640, 480, kCVPixelFormatType_422YpCbCr8, nil);
		capture(device, 1280, 720, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil);
		capture(device, 1280, 720, kCVPixelFormatType_32BGRA, save);
	}
	if (failures)
		printf("FAILED %d\n", failures);
	else
		printf("ALL PASSED\n");
	return failures != 0;
}
