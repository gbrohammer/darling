/*
 This file is part of Darling.

 Copyright (C) 2017 Lubos Dolezel
 Copyright (C) 2026 Darling Developers

 Darling is free software: you can redistribute it and/or modify
 it under the terms of the GNU General Public License as published by
 the Free Software Foundation, either version 3 of the License, or
 (at your option) any later version.

 Darling is distributed in the hope that it will be useful,
 but WITHOUT ANY WARRANTY; without even the implied warranty of
 MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 GNU General Public License for more details.

 You should have received a copy of the GNU General Public License
 along with Darling.  If not, see <http://www.gnu.org/licenses/>.
*/

#import "AVCaptureCameraInternal.h"
#include <CoreAudio/AudioHardware.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#import <darling-stub-forwarding.h>

NSString *const AVCaptureDeviceActiveFormatDidChangeInternalNotification = @"_AVCaptureDeviceActiveFormatDidChange";

typedef OSStatus (*GetPropertyDataFunc)(AudioObjectID, const AudioObjectPropertyAddress*, UInt32, const void*, UInt32*, void*);

// CoreAudio is only loaded if a client asks about the microphone, as it brings
// in the audio backend, which most AVFoundation clients have no use for.
static BOOL hasDefaultInputDevice(void)
{
	static GetPropertyDataFunc getPropertyData;
	static dispatch_once_t once;

	dispatch_once(&once, ^{
		void* coreAudio = dlopen("/System/Library/Frameworks/CoreAudio.framework/CoreAudio", RTLD_LAZY | RTLD_LOCAL);
		if (coreAudio)
			getPropertyData = (GetPropertyDataFunc) dlsym(coreAudio, "AudioObjectGetPropertyData");
	});

	if (!getPropertyData)
		return NO;

	AudioDeviceID device = kAudioObjectUnknown;
	UInt32 size = sizeof(device);
	AudioObjectPropertyAddress address = {
		kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMaster
	};

	return getPropertyData(kAudioObjectSystemObject, &address, 0, NULL, &size, &device) == noErr
		&& device != kAudioObjectUnknown;
}

// The transport types macOS reports (IOAudioTypes.h): 'usb ' and 'bltn'.
enum { TransportTypeUSB = 0x75736220, TransportTypeBuiltIn = 0x626c746e };

@implementation AVCaptureDevice {
	AVCaptureCameraInfo *_cameraInfo;
	NSArray<AVCaptureDeviceFormat *> *_formats;
	AVCaptureDeviceFormat *_activeFormat;
	CMTime _activeMinFrameDuration, _activeMaxFrameDuration;
	BOOL _connected;
	NSInteger _lockCount;
	BOOL _changedWhileLocked;
}

#pragma mark Cameras

// The camera devices by unique ID: one object for a camera as long as it is connected. Main thread or under
// the lock.
static NSMutableDictionary<NSString *, AVCaptureDevice *> *cameraDevices;
static NSMutableArray<NSString *> *cameraOrder;

static void updateCameraDevices(NSArray<AVCaptureCameraInfo *> *cameras, NSMutableArray *connected, NSMutableArray *disconnected);

+ (NSArray<AVCaptureDevice *> *) _cameraDevices {
	AVCaptureCameraBackend *backend = [AVCaptureCameraBackend sharedBackend];
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		cameraDevices = [NSMutableDictionary new];
		cameraOrder = [NSMutableArray new];
		if (backend == nil)
			return;
		[[NSNotificationCenter defaultCenter] addObserverForName: AVCaptureCameraBackendCamerasChangedNotification
		                                                  object: backend
		                                                   queue: nil
		                                              usingBlock: ^(NSNotification *note) {
			NSMutableArray *connected = [NSMutableArray array], *disconnected = [NSMutableArray array];
			@synchronized (cameraDevices) {
				updateCameraDevices([backend cameras], connected, disconnected);
			}
			for (AVCaptureDevice *device in disconnected)
				[[NSNotificationCenter defaultCenter] postNotificationName: AVCaptureDeviceWasDisconnectedNotification object: device];
			for (AVCaptureDevice *device in connected)
				[[NSNotificationCenter defaultCenter] postNotificationName: AVCaptureDeviceWasConnectedNotification object: device];
		}];
	});
	if (backend == nil)
		return @[];
	NSArray *cameras = [backend cameras];
	NSMutableArray *result = [NSMutableArray array];
	@synchronized (cameraDevices) {
		updateCameraDevices(cameras, nil, nil);
		for (NSString *uniqueID in cameraOrder)
			[result addObject: cameraDevices[uniqueID]];
	}
	return result;
}

static void updateCameraDevices(NSArray<AVCaptureCameraInfo *> *cameras, NSMutableArray *connected, NSMutableArray *disconnected)
{
	NSMutableSet *present = [NSMutableSet set];
	for (AVCaptureCameraInfo *camera in cameras) {
		[present addObject: camera.uniqueID];
		if (cameraDevices[camera.uniqueID] != nil)
			continue;
		AVCaptureDevice *device = [[[AVCaptureDevice alloc] _initWithCamera: camera] autorelease];
		cameraDevices[camera.uniqueID] = device;
		[cameraOrder addObject: camera.uniqueID];
		[connected addObject: device];
	}
	for (NSString *uniqueID in [[cameraOrder copy] autorelease]) {
		if ([present containsObject: uniqueID])
			continue;
		AVCaptureDevice *device = cameraDevices[uniqueID];
		device->_connected = NO;
		[disconnected addObject: device];
		[cameraOrder removeObject: uniqueID];
		[cameraDevices removeObjectForKey: uniqueID];
	}
}

- (instancetype) _initWithCamera: (AVCaptureCameraInfo *) camera {
	if (!(self = [super init]))
		return nil;
	_cameraInfo = [camera retain];
	_connected = YES;
	NSMutableArray *formats = [NSMutableArray array];
	for (AVCaptureCameraMode *mode in camera.modes)
		[formats addObject: [AVCaptureDeviceFormat _formatWithMode: mode]];
	_formats = [formats copy];
	// The default: the largest mode at 30 frames per second or more up to 1920x1080, else the largest.
	for (AVCaptureDeviceFormat *format in _formats) {
		AVCaptureCameraMode *mode = [format _mode];
		if (mode.width <= 1920 && mode.height <= 1080 && [mode maxRate] >= 29.9) {
			_activeFormat = [format retain];
			break;
		}
	}
	if (_activeFormat == nil)
		_activeFormat = [[_formats firstObject] retain];
	_activeMinFrameDuration = kCMTimeInvalid;
	_activeMaxFrameDuration = kCMTimeInvalid;
	return self;
}

- (void) dealloc {
	[_cameraInfo release];
	[_formats release];
	[_activeFormat release];
	[super dealloc];
}

- (AVCaptureCameraInfo *) _camera {
	return _cameraInfo;
}

- (double) _activeFrameRate {
	CMTime duration;
	@synchronized (self) {
		duration = _activeMinFrameDuration;
	}
	double highest = [[_activeFormat _mode] maxRate];
	if (CMTIME_IS_VALID(duration) && duration.value > 0) {
		double rate = (double) duration.timescale / (double) duration.value;
		return highest > 0 ? MIN(rate, highest) : rate;
	}
	return highest;
}

+ (NSArray *) devices {
	return [self _cameraDevices];
}

+ (NSArray *) devicesWithMediaType: (AVMediaType) mediaType {
	if ([mediaType isEqualToString: AVMediaTypeVideo])
		return [self _cameraDevices];
	return @[];
}

+ (AVCaptureDevice *) defaultDeviceWithMediaType: (AVMediaType) mediaType {
	return [[self devicesWithMediaType: mediaType] firstObject];
}

+ (AVCaptureDevice *) deviceWithUniqueID: (NSString *) deviceUniqueID {
	for (AVCaptureDevice *device in [self _cameraDevices]) {
		if ([device.uniqueID isEqualToString: deviceUniqueID])
			return device;
	}
	return nil;
}

+ (AVAuthorizationStatus) authorizationStatusForMediaType: (AVMediaType) mediaType {
	if (![mediaType isEqualToString: AVMediaTypeAudio] && ![mediaType isEqualToString: AVMediaTypeVideo])
	{
		[NSException raise: NSInvalidArgumentException
			format: @"Media type must be AVMediaTypeVideo or AVMediaTypeAudio, not %@", mediaType];
	}

	// There is no consent database to ask: Linux does not ask the user before an application uses a camera or a
	// microphone, so what can work is allowed and what can't is refused. Cameras are PipeWire's (where they come
	// and go, so its presence is what counts); the microphone is CoreAudio's default input.
	if ([mediaType isEqualToString: AVMediaTypeVideo])
		return [AVCaptureCameraBackend sharedBackend] != nil ? AVAuthorizationStatusAuthorized : AVAuthorizationStatusRestricted;
	if (!hasDefaultInputDevice())
		return AVAuthorizationStatusRestricted;

	return AVAuthorizationStatusAuthorized;
}

+ (void) requestAccessForMediaType: (AVMediaType) mediaType completionHandler: (void (^)(BOOL granted)) handler {
	const BOOL granted = [self authorizationStatusForMediaType: mediaType] == AVAuthorizationStatusAuthorized;

	// The handler is documented to run on an arbitrary queue, so it can't run inside this
	// call: a caller may be holding a lock the handler takes, or waiting for it on this thread.
	void (^copiedHandler)(BOOL) = [handler copy];
	dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
		copiedHandler(granted);
		[copiedHandler release];
	});
}

#pragma mark Properties

- (NSString *) uniqueID {
	return _cameraInfo.uniqueID;
}

- (NSString *) modelID {
	return _cameraInfo.modelID;
}

- (NSString *) localizedName {
	return _cameraInfo.localizedName;
}

- (NSString *) manufacturer {
	return _cameraInfo.manufacturer;
}

- (int32_t) transportType {
	return _cameraInfo.usb ? TransportTypeUSB : TransportTypeBuiltIn;
}

- (AVCaptureDeviceType) deviceType {
	return _cameraInfo.usb ? AVCaptureDeviceTypeExternal : AVCaptureDeviceTypeBuiltInWideAngleCamera;
}

- (AVCaptureDevicePosition) position {
	return AVCaptureDevicePositionUnspecified;
}

- (BOOL) isConnected {
	return _connected;
}

- (BOOL) isSuspended {
	return NO;
}

- (BOOL) isInUseByAnotherApplication {
	return NO;
}

- (BOOL) hasMediaType: (AVMediaType) mediaType {
	return _cameraInfo != nil && [mediaType isEqualToString: AVMediaTypeVideo];
}

- (BOOL) supportsAVCaptureSessionPreset: (NSString *) preset {
	return _cameraInfo != nil;
}

- (NSArray<AVCaptureDeviceFormat *> *) formats {
	return _formats;
}

- (AVCaptureDeviceFormat *) activeFormat {
	@synchronized (self) {
		return [[_activeFormat retain] autorelease];
	}
}

- (void) _activeFormatChanged {
	@synchronized (self) {
		if (_lockCount > 0) {
			_changedWhileLocked = YES;
			return;
		}
	}
	[[NSNotificationCenter defaultCenter] postNotificationName: AVCaptureDeviceActiveFormatDidChangeInternalNotification object: self];
}

- (void) setActiveFormat: (AVCaptureDeviceFormat *) format {
	if (format == nil || ![_formats containsObject: format])
		[NSException raise: NSInvalidArgumentException format: @"Unsupported format (%@)", format];
	@synchronized (self) {
		AVCaptureDeviceFormat *own = _formats[[_formats indexOfObject: format]];
		[_activeFormat release];
		_activeFormat = [own retain];
		// Setting a format resets the frame durations to its defaults, as on macOS.
		_activeMinFrameDuration = kCMTimeInvalid;
		_activeMaxFrameDuration = kCMTimeInvalid;
	}
	[self _activeFormatChanged];
}

- (CMTime) activeVideoMinFrameDuration {
	@synchronized (self) {
		if (CMTIME_IS_VALID(_activeMinFrameDuration))
			return _activeMinFrameDuration;
		return [[[_activeFormat videoSupportedFrameRateRanges] firstObject] minFrameDuration];
	}
}

- (void) setActiveVideoMinFrameDuration: (CMTime) duration {
	@synchronized (self) {
		_activeMinFrameDuration = duration;
	}
	[self _activeFormatChanged];
}

- (CMTime) activeVideoMaxFrameDuration {
	@synchronized (self) {
		if (CMTIME_IS_VALID(_activeMaxFrameDuration))
			return _activeMaxFrameDuration;
		return [[[_activeFormat videoSupportedFrameRateRanges] lastObject] maxFrameDuration];
	}
}

- (void) setActiveVideoMaxFrameDuration: (CMTime) duration {
	@synchronized (self) {
		_activeMaxFrameDuration = duration;
	}
}

- (BOOL) lockForConfiguration: (NSError **) outError {
	@synchronized (self) {
		_lockCount++;
	}
	return YES;
}

- (void) unlockForConfiguration {
	BOOL changed = NO;
	@synchronized (self) {
		if (_lockCount > 0 && --_lockCount == 0) {
			changed = _changedWhileLocked;
			_changedWhileLocked = NO;
		}
	}
	if (changed)
		[self _activeFormatChanged];
}

- (NSString *) description {
	return [NSString stringWithFormat: @"<AVCaptureDevice: %p [%@][%@]>", self, self.localizedName, self.uniqueID];
}

#pragma mark Unimplemented

- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector {
    return [super methodSignatureForSelector: aSelector] ?: DarlingStubMethodSignature(aSelector);
}

- (void)forwardInvocation:(NSInvocation *)anInvocation {
    DarlingStubForwardInvocation(self, anInvocation);
}

+ (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector {
    return [super methodSignatureForSelector: aSelector] ?: DarlingStubMethodSignature(aSelector);
}

+ (void)forwardInvocation:(NSInvocation *)anInvocation {
    DarlingStubForwardInvocation(self, anInvocation);
}

@end

@implementation AVCaptureDeviceDiscoverySession {
	NSArray<AVCaptureDeviceType> *_deviceTypes;
	AVMediaType _mediaType;
	AVCaptureDevicePosition _position;
}

+ (instancetype) discoverySessionWithDeviceTypes: (NSArray<AVCaptureDeviceType> *) deviceTypes
                                       mediaType: (AVMediaType) mediaType
                                        position: (AVCaptureDevicePosition) position {
	AVCaptureDeviceDiscoverySession *session = [[[self alloc] init] autorelease];
	session->_deviceTypes = [deviceTypes copy];
	session->_mediaType = [mediaType copy];
	session->_position = position;
	return session;
}

- (void) dealloc {
	[_deviceTypes release];
	[_mediaType release];
	[super dealloc];
}

- (NSArray<AVCaptureDevice *> *) devices {
	NSArray *candidates = _mediaType ? [AVCaptureDevice devicesWithMediaType: _mediaType] : [AVCaptureDevice devices];
	NSMutableArray *result = [NSMutableArray array];
	for (AVCaptureDevice *device in candidates) {
		if (![_deviceTypes containsObject: device.deviceType])
			continue;
		if (_position != AVCaptureDevicePositionUnspecified && device.position != _position)
			continue;
		[result addObject: device];
	}
	return result;
}

@end
