/*
 This file is part of Darling.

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

// ScreenCaptureKit on the desktop's screen cast portal and PipeWire (SCKPortal, SCKCapture). What an application
// sees follows macOS 27.2.1 (notes/macos-observations/screencapturekit.md in the Darling-for-Teams notes): the
// shareable content, the defaults of a configuration, the attachments of each frame, idle frames of a display
// stream, and the errors. Where Wayland differs: a stream (or the picker) asks the user in the desktop's
// dialog what to share, since an application cannot pick a screen or a window by itself there.

#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <CoreVideo/CoreVideo.h>
#import <CoreMedia/CMSync.h>
#import <CoreMedia/CMFormatDescription.h>
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>
#include <math.h>
#import "SCKPortal.h"
#import "SCKCapture.h"

NSString *const SCStreamErrorDomain = @"com.apple.ScreenCaptureKit.SCStreamErrorDomain";

SCStreamFrameInfo const SCStreamFrameInfoStatus = @"SCStreamUpdateFrameStatus";
SCStreamFrameInfo const SCStreamFrameInfoDisplayTime = @"SCStreamUpdateFrameDisplayTime";
SCStreamFrameInfo const SCStreamFrameInfoScaleFactor = @"SCStreamUpdateFrameDisplayResolution";
SCStreamFrameInfo const SCStreamFrameInfoContentScale = @"SCStreamUpdateFrameContentScale";
SCStreamFrameInfo const SCStreamFrameInfoContentRect = @"SCStreamUpdateFrameContentRect";
SCStreamFrameInfo const SCStreamFrameInfoDirtyRects = @"SCStreamUpdateFrameDirtyRect";
SCStreamFrameInfo const SCStreamFrameInfoScreenRect = @"SCStreamUpdateFrameScreenRect";
SCStreamFrameInfo const SCStreamFrameInfoBoundingRect = @"SCStreamUpdateFrameBoundingRect";
SCStreamFrameInfo const SCStreamFrameInfoPresenterOverlayContentRect = @"SCStreamUpdateFramePresenterOverlayContentRect";
// keys macOS adds that have no public constant
static NSString *const SCStreamFrameInfoStreamID = @"SCStreamUpdateStreamID";
static NSString *const SCStreamFrameInfoCaptureLatencyTime = @"SCStreamMetricCaptureLatencyTime";
static NSString *const SCStreamFrameInfoCornerRadius = @"SCStreamUpdateFrameCornerRadius";

static void completeLater(void (^handler)(id, NSError *), id value, NSError *error)
{
	if (handler == nil)
		return;
	handler = [handler copy];
	[value retain];
	[error retain];
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		handler(value, error);
		[handler release];
		[value release];
		[error release];
	});
}

static void completeErrorLater(void (^handler)(NSError *), NSError *error)
{
	if (handler == nil)
		return;
	handler = [handler copy];
	[error retain];
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		handler(error);
		[handler release];
		[error release];
	});
}

// The backing scale of a display: its pixels per point.
static CGFloat displayScale(CGDirectDisplayID display)
{
	CGRect bounds = CGDisplayBounds(display);
	size_t pixels = CGDisplayPixelsWide(display);
	return bounds.size.width > 0 && pixels > 0 ? MAX(1, round(pixels / bounds.size.width)) : 1;
}

static NSDictionary *rectDictionary(CGRect rect)
{
	return [(NSDictionary *) CGRectCreateDictionaryRepresentation(rect) autorelease];
}

#pragma mark - Shareable content

@interface SCRunningApplication ()
- (instancetype) initWithBundleIdentifier: (NSString *) bundleIdentifier name: (NSString *) name processID: (pid_t) pid;
@end

@implementation SCRunningApplication
@synthesize bundleIdentifier = _bundleIdentifier, applicationName = _applicationName, processID = _processID;

- (instancetype) initWithBundleIdentifier: (NSString *) bundleIdentifier name: (NSString *) name processID: (pid_t) pid
{
	if (!(self = [super init]))
		return nil;
	_bundleIdentifier = [bundleIdentifier copy];
	_applicationName = [name copy];
	_processID = pid;
	return self;
}

- (void) dealloc
{
	[_bundleIdentifier release];
	[_applicationName release];
	[super dealloc];
}
@end

@interface SCWindow ()
- (instancetype) initWithID: (CGWindowID) windowID frame: (CGRect) frame title: (NSString *) title layer: (NSInteger) layer
                application: (SCRunningApplication *) application onScreen: (BOOL) onScreen;
@end

@implementation SCWindow
@synthesize windowID = _windowID, frame = _frame, title = _title, windowLayer = _windowLayer,
	owningApplication = _owningApplication, onScreen = _onScreen, active = _active;

- (instancetype) initWithID: (CGWindowID) windowID frame: (CGRect) frame title: (NSString *) title layer: (NSInteger) layer
                application: (SCRunningApplication *) application onScreen: (BOOL) onScreen
{
	if (!(self = [super init]))
		return nil;
	_windowID = windowID;
	_frame = frame;
	_title = [title copy];
	_windowLayer = layer;
	_owningApplication = [application retain];
	_onScreen = onScreen;
	_active = onScreen;
	return self;
}

- (void) dealloc
{
	[_title release];
	[_owningApplication release];
	[super dealloc];
}
@end

@interface SCDisplay ()
- (instancetype) initWithID: (CGDirectDisplayID) display;
@end

@implementation SCDisplay
@synthesize displayID = _displayID, width = _width, height = _height, frame = _frame;

- (instancetype) initWithID: (CGDirectDisplayID) display
{
	if (!(self = [super init]))
		return nil;
	_displayID = display;
	_frame = CGDisplayBounds(display);
	_width = (NSInteger) _frame.size.width;
	_height = (NSInteger) _frame.size.height;
	return self;
}
@end

@interface SCShareableContent ()
- (instancetype) initExcludingDesktopWindows: (BOOL) excludeDesktop onScreenWindowsOnly: (BOOL) onScreenOnly
                                currentProcess: (BOOL) currentProcess;
@end

@implementation SCShareableContent {
	NSArray *_windows, *_displays, *_applications;
}
@synthesize windows = _windows, displays = _displays, applications = _applications;

// Darling's displays, and the windows its window list knows (the X11 windows of the desktop's X server: on
// Wayland, those of X11 applications only, which is all an application may see there).
- (instancetype) initExcludingDesktopWindows: (BOOL) excludeDesktop onScreenWindowsOnly: (BOOL) onScreenOnly
                                currentProcess: (BOOL) currentProcess
{
	if (!(self = [super init]))
		return nil;
	CGDirectDisplayID ids[16];
	uint32_t count = 0;
	NSMutableArray *displays = [NSMutableArray array];
	if (CGGetActiveDisplayList(16, ids, &count) == kCGErrorSuccess) {
		for (uint32_t i = 0; i < count; i++)
			[displays addObject: [[[SCDisplay alloc] initWithID: ids[i]] autorelease]];
	}
	_displays = [displays copy];

	NSMutableArray *windows = [NSMutableArray array];
	NSMutableDictionary *applications = [NSMutableDictionary dictionary];
	CGWindowListOption option = (onScreenOnly ? kCGWindowListOptionOnScreenOnly : kCGWindowListOptionAll) |
	                            (excludeDesktop ? kCGWindowListExcludeDesktopElements : 0);
	NSArray *list = [(NSArray *) CGWindowListCopyWindowInfo(option, kCGNullWindowID) autorelease];
	pid_t me = getpid();
	for (NSDictionary *info in list) {
		pid_t pid = [info[(id) kCGWindowOwnerPID] intValue];
		if (currentProcess && pid != me)
			continue;
		SCRunningApplication *application = applications[@(pid)];
		if (application == nil) {
			// The bundle identifier is only known for this process; other owners are named by the window list.
			NSString *bundle = pid == me ? [[NSBundle mainBundle] bundleIdentifier] : nil;
			application = [[[SCRunningApplication alloc] initWithBundleIdentifier: bundle ?: @""
			                                                                 name: info[(id) kCGWindowOwnerName] ?: @""
			                                                            processID: pid] autorelease];
			applications[@(pid)] = application;
		}
		CGRect frame = CGRectZero;
		if (info[(id) kCGWindowBounds] != nil)
			CGRectMakeWithDictionaryRepresentation((CFDictionaryRef) info[(id) kCGWindowBounds], &frame);
		[windows addObject: [[[SCWindow alloc] initWithID: [info[(id) kCGWindowNumber] unsignedIntValue]
		                                            frame: frame
		                                            title: info[(id) kCGWindowName] ?: @""
		                                            layer: [info[(id) kCGWindowLayer] integerValue]
		                                      application: application
		                                         onScreen: [info[(id) kCGWindowIsOnscreen] boolValue]] autorelease]];
	}
	_windows = [windows copy];
	_applications = [[applications allValues] copy];
	return self;
}

- (void) dealloc
{
	[_windows release];
	[_displays release];
	[_applications release];
	[super dealloc];
}

// The content is listed without asking: on macOS the permission is asked once per application, and the
// desktop asks here when a stream starts, which is when the user decides.
+ (void) getShareableContentWithCompletionHandler: (void (^)(SCShareableContent *, NSError *)) completionHandler
{
	[self getShareableContentExcludingDesktopWindows: NO onScreenWindowsOnly: YES completionHandler: completionHandler];
}

+ (void) getCurrentProcessShareableContentWithCompletionHandler: (void (^)(SCShareableContent *, NSError *)) completionHandler
{
	SCShareableContent *content = [[[self alloc] initExcludingDesktopWindows: NO onScreenWindowsOnly: NO
	                                                           currentProcess: YES] autorelease];
	completeLater((void (^)(id, NSError *)) completionHandler, content, nil);
}

+ (void) getShareableContentExcludingDesktopWindows: (BOOL) excludeDesktopWindows
                                onScreenWindowsOnly: (BOOL) onScreenWindowsOnly
                                  completionHandler: (void (^)(SCShareableContent *, NSError *)) completionHandler
{
	if (completionHandler == nil)
		return;
	completionHandler = [completionHandler copy];
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		SCShareableContent *content = [[self alloc] initExcludingDesktopWindows: excludeDesktopWindows
		                                                   onScreenWindowsOnly: onScreenWindowsOnly
		                                                        currentProcess: NO];
		completionHandler(content, nil);
		[content release];
		[completionHandler release];
	});
}

@end

#pragma mark - Filters

@interface SCContentFilter ()
// The portal session and stream the picker started for this filter, which a stream takes over instead of asking
// the user again.
- (instancetype) initWithPortalSession: (SCKPortalSession *) session stream: (SCKPortalStream *) stream;
- (SCKPortalSession *) takePortalSession;
@property (readonly) SCKPortalStream *portalStream;
@property (readonly) SCDisplay *display;
@property (readonly) SCWindow *window;
@end

@implementation SCContentFilter {
	SCKPortalSession *_session;
	SCKPortalStream *_portalStream;
	SCDisplay *_display;
	SCWindow *_window;
}
@synthesize contentRect = _contentRect, pointPixelScale = _pointPixelScale, style = _style, streamType = _streamType,
	includeMenuBar = _includeMenuBar, portalStream = _portalStream, display = _display, window = _window;

- (instancetype) initWithDisplay: (SCDisplay *) display
{
	if (!(self = [super init]))
		return nil;
	_display = [display retain];
	_style = SCShareableContentStyleDisplay;
	_streamType = SCStreamTypeDisplay;
	_contentRect = CGRectMake(0, 0, display.frame.size.width, display.frame.size.height);
	_pointPixelScale = displayScale(display.displayID);
	_includeMenuBar = YES;
	return self;
}

- (instancetype) initWithDesktopIndependentWindow: (SCWindow *) window
{
	if (!(self = [super init]))
		return nil;
	_window = [window retain];
	_style = SCShareableContentStyleWindow;
	_streamType = SCStreamTypeWindow;
	_contentRect = window.frame;
	_pointPixelScale = displayScale(CGMainDisplayID());
	return self;
}

// The desktop's dialog chooses the screen; which windows are left out or kept is not something it offers.
- (instancetype) initWithDisplay: (SCDisplay *) display excludingWindows: (NSArray *) excluded
{
	return [self initWithDisplay: display];
}

- (instancetype) initWithDisplay: (SCDisplay *) display includingWindows: (NSArray *) included
{
	return [self initWithDisplay: display];
}

- (instancetype) initWithDisplay: (SCDisplay *) display excludingApplications: (NSArray *) applications
                exceptingWindows: (NSArray *) exceptingWindows
{
	return [self initWithDisplay: display];
}

- (instancetype) initWithPortalSession: (SCKPortalSession *) session stream: (SCKPortalStream *) stream
{
	if (!(self = [super init]))
		return nil;
	_session = [session retain];
	_portalStream = [stream retain];
	BOOL window = stream.sourceType == SCKPortalSourceWindow;
	_style = window ? SCShareableContentStyleWindow : SCShareableContentStyleDisplay;
	_streamType = window ? SCStreamTypeWindow : SCStreamTypeDisplay;
	_contentRect = stream.frame;
	if (!window)
		_contentRect.origin = CGPointZero;
	_pointPixelScale = displayScale(CGMainDisplayID());
	return self;
}

- (SCKPortalSession *) takePortalSession
{
	SCKPortalSession *session = _session;
	_session = nil;
	return [session autorelease];
}

- (void) dealloc
{
	[_session release];
	[_portalStream release];
	[_display release];
	[_window release];
	[super dealloc];
}

@end

#pragma mark - Configuration

@implementation SCStreamConfiguration
@synthesize width = _width, height = _height, minimumFrameInterval = _minimumFrameInterval, pixelFormat = _pixelFormat,
	scalesToFit = _scalesToFit, sourceRect = _sourceRect, destinationRect = _destinationRect, queueDepth = _queueDepth,
	showsCursor = _showsCursor, capturesAudio = _capturesAudio, sampleRate = _sampleRate, channelCount = _channelCount,
	excludesCurrentProcessAudio = _excludesCurrentProcessAudio, streamName = _streamName, backgroundColor = _backgroundColor,
	colorSpaceName = _colorSpaceName, colorMatrix = _colorMatrix, captureResolution = _captureResolution,
	captureDynamicRange = _captureDynamicRange, preservesAspectRatio = _preservesAspectRatio, shouldBeOpaque = _shouldBeOpaque,
	ignoreShadowsDisplay = _ignoreShadowsDisplay, ignoreShadowsSingleWindow = _ignoreShadowsSingleWindow,
	ignoreGlobalClipDisplay = _ignoreGlobalClipDisplay, ignoreGlobalClipSingleWindow = _ignoreGlobalClipSingleWindow,
	includeChildWindows = _includeChildWindows, captureMicrophone = _captureMicrophone,
	microphoneCaptureDeviceID = _microphoneCaptureDeviceID, showMouseClicks = _showMouseClicks;

// macOS's defaults: the main display's size, '420v', 1/60 s, a queue of 8, the cursor shown, no scaling.
- (instancetype) init
{
	if (!(self = [super init]))
		return nil;
	CGRect main = CGDisplayBounds(CGMainDisplayID());
	_width = (size_t) main.size.width;
	_height = (size_t) main.size.height;
	_pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
	_minimumFrameInterval = CMTimeMake(1, 60);
	_queueDepth = 8;
	_showsCursor = YES;
	_preservesAspectRatio = YES;
	_sampleRate = 48000;
	_channelCount = 2;
	return self;
}

- (void) dealloc
{
	[_streamName release];
	[_microphoneCaptureDeviceID release];
	[super dealloc];
}

@end

@implementation SCRecordingOutputConfiguration

@synthesize outputURL = _outputURL, videoCodecType = _videoCodecType, outputFileType = _outputFileType;

- (void) dealloc
{
	[_outputURL release];
	[_videoCodecType release];
	[_outputFileType release];
	[super dealloc];
}

@end

@implementation SCRecordingOutput

- (instancetype) initWithConfiguration: (SCRecordingOutputConfiguration *) recordingOutputConfiguration
                              delegate: (id<SCRecordingOutputDelegate>) delegate
{
	return [super init];
}

@end

#pragma mark - Streams

// An output and the queue its sample buffers are delivered on.
@interface SCKOutput : NSObject {
@public
	id<SCStreamOutput> output;
	SCStreamOutputType type;
	dispatch_queue_t queue;
	volatile int32_t pending; // buffers handed to the queue and not yet delivered
}
@end

@implementation SCKOutput
- (void) dealloc
{
	if (queue)
		dispatch_release(queue);
	[super dealloc];
}
@end

@implementation SCStream {
	SCContentFilter *_filter;
	id<SCStreamDelegate> _delegate; // not retained, as on macOS
	NSMutableArray<SCKOutput *> *_outputs;   // under @synchronized(self)
	dispatch_queue_t _control;               // start, stop and updates, in order
	SCKPortalSession *_session;
	SCKCapture *_capture;
	BOOL _running;
	// configuration (under @synchronized(self))
	size_t _width, _height;
	OSType _pixelFormat;
	BOOL _scalesToFit;
	CMTime _interval;
	NSInteger _queueDepth;
	BOOL _showsCursor;
	// frames
	NSString *_streamID;
	dispatch_source_t _idleTimer;
	uint64_t _lastFrameTime;   // mach time of the last frame from the desktop (0: none yet)
	uint64_t _lastDelivered;   // mach time of the last buffer handed to the outputs
	NSDictionary *_lastPlacement; // the attachments that say where the content is, for idle frames
	CVPixelBufferRef _pending;    // the newest frame not handed out yet
	NSDictionary *_pendingPlacement;
	double _timerSeconds;         // the delivery clock's period
	// DARLING_SCREENCAPTUREKIT_DEBUG: buffers the outputs took, dropped for a full queue, and still waiting
	volatile int64_t _statDelivered, _statDropped;
	uint64_t _statStart;
}

- (instancetype) initWithFilter: (SCContentFilter *) contentFilter configuration: (SCStreamConfiguration *) streamConfig
                       delegate: (id<SCStreamDelegate>) delegate
{
	if (!(self = [super init]))
		return nil;
	_filter = [contentFilter retain];
	_delegate = delegate;
	_outputs = [NSMutableArray new];
	_control = dispatch_queue_create("com.apple.ScreenCaptureKit.stream", DISPATCH_QUEUE_SERIAL);
	_streamID = [[[NSUUID UUID] UUIDString] copy];
	[self takeConfiguration: streamConfig];
	return self;
}

- (void) takeConfiguration: (SCStreamConfiguration *) configuration
{
	@synchronized (self) {
		_width = configuration.width;
		_height = configuration.height;
		_pixelFormat = configuration.pixelFormat;
		_scalesToFit = configuration.scalesToFit;
		_interval = configuration.minimumFrameInterval;
		_queueDepth = configuration.queueDepth > 0 ? configuration.queueDepth : 8;
		_showsCursor = configuration.showsCursor;
	}
	[_capture setWidth: _width height: _height pixelFormat: _pixelFormat scalesToFit: _scalesToFit];
}

- (void) dealloc
{
	[self stopCaptureNow];
	[_filter release];
	[_outputs release];
	dispatch_release(_control);
	[_streamID release];
	[_lastPlacement release];
	[_pendingPlacement release];
	if (_pending)
		CVPixelBufferRelease(_pending);
	[super dealloc];
}

- (BOOL) addStreamOutput: (id<SCStreamOutput>) output type: (SCStreamOutputType) type
      sampleHandlerQueue: (dispatch_queue_t) sampleHandlerQueue error: (NSError **) error
{
	if (output == nil) {
		if (error)
			*error = SCKError(SCStreamErrorInvalidParameter, @"The stream output is nil");
		return NO;
	}
	SCKOutput *entry = [[SCKOutput new] autorelease];
	entry->output = output;
	entry->type = type;
	entry->queue = sampleHandlerQueue ?: dispatch_queue_create("com.apple.ScreenCaptureKit.output", DISPATCH_QUEUE_SERIAL);
	if (sampleHandlerQueue)
		dispatch_retain(sampleHandlerQueue);
	@synchronized (self) {
		[_outputs addObject: entry];
	}
	return YES;
}

- (BOOL) removeStreamOutput: (id<SCStreamOutput>) output type: (SCStreamOutputType) type error: (NSError **) error
{
	@synchronized (self) {
		for (SCKOutput *entry in [[_outputs copy] autorelease]) {
			if (entry->output == output && entry->type == type) {
				[_outputs removeObject: entry];
				return YES;
			}
		}
	}
	if (error)
		*error = SCKError(SCStreamErrorInvalidParameter, @"The stream output was not added");
	return NO;
}

- (BOOL) addRecordingOutput: (SCRecordingOutput *) recordingOutput error: (NSError **) error
{
	if (error)
		*error = SCKError(SCStreamErrorInternalError, @"Recording outputs are not available");
	return NO;
}

- (BOOL) removeRecordingOutput: (SCRecordingOutput *) recordingOutput error: (NSError **) error
{
	if (error)
		*error = SCKError(SCStreamErrorInternalError, @"Recording outputs are not available");
	return NO;
}

#pragma mark Frames

// The sample buffer of a frame: its image (none for an idle frame) and the attachments macOS gives it.
static CMSampleBufferRef newSampleBuffer(CVPixelBufferRef image, NSDictionary *info)
{
	CMSampleTimingInfo timing = { kCMTimeInvalid, CMClockGetTime(CMClockGetHostTimeClock()), kCMTimeInvalid };
	CMSampleBufferRef buffer = NULL;
	if (image != NULL) {
		CMVideoFormatDescriptionRef format = NULL;
		if (CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault, image, &format) != noErr)
			return NULL;
		CMSampleBufferCreateReadyWithImageBuffer(kCFAllocatorDefault, image, format, &timing, &buffer);
		CFRelease(format);
	} else {
		CMSampleBufferCreate(kCFAllocatorDefault, NULL, true, NULL, NULL, NULL, 1, 1, &timing, 0, NULL, &buffer);
	}
	if (buffer == NULL)
		return NULL;
	CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, true);
	if (attachments != NULL && CFArrayGetCount(attachments) > 0) {
		CFMutableDictionaryRef dictionary = (CFMutableDictionaryRef) CFArrayGetValueAtIndex(attachments, 0);
		for (NSString *key in info)
			CFDictionarySetValue(dictionary, key, info[key]);
	}
	return buffer;
}

// Hands a sample buffer to the screen outputs, each on its queue. An output that still has queueDepth buffers
// waiting gets none: as on macOS, a slow consumer loses frames rather than the stream piling them up.
- (void) deliver: (CMSampleBufferRef) buffer
{
	NSArray *outputs;
	NSInteger depth;
	@synchronized (self) {
		outputs = [[_outputs copy] autorelease];
		depth = _queueDepth;
	}
	for (SCKOutput *entry in outputs) {
		if (entry->type != SCStreamOutputTypeScreen || ![entry->output respondsToSelector: @selector(stream:didOutputSampleBuffer:ofType:)])
			continue;
		if (__sync_add_and_fetch(&entry->pending, 1) > depth) {
			__sync_sub_and_fetch(&entry->pending, 1);
			__sync_add_and_fetch(&_statDropped, 1);
			continue;
		}
		CFRetain(buffer);
		[entry retain];
		[self retain];
		dispatch_async(entry->queue, ^{
			[entry->output stream: self didOutputSampleBuffer: buffer ofType: SCStreamOutputTypeScreen];
			__sync_sub_and_fetch(&entry->pending, 1);
			__sync_add_and_fetch(&self->_statDelivered, 1);
			CFRelease(buffer);
			[entry release];
			[self release];
		});
	}
}

- (NSDictionary *) infoWithStatus: (SCFrameStatus) status placement: (NSDictionary *) placement
{
	NSMutableDictionary *info = [NSMutableDictionary dictionaryWithDictionary: placement ?: @{}];
	uint64_t now = mach_absolute_time();
	info[SCStreamFrameInfoStatus] = @(status);
	info[SCStreamFrameInfoDisplayTime] = @(now);
	info[SCStreamFrameInfoStreamID] = _streamID;
	info[SCStreamFrameInfoCaptureLatencyTime] = @(CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock())));
	return info;
}

// Where the content of a frame is, as macOS describes it: rectangles in points, the content's own size in
// ContentRect and BoundingRect, where it is on the screen in ScreenRect, and the whole of it as dirty.
// ScaleFactor is the content's pixels per point, ContentScale how much the content was scaled into the frame
// (1 when its points are shown 1:1, as macOS reports for a 1920x1080 display in a 1920x1080 frame).
- (NSDictionary *) placementForContent: (CGRect) placed scale: (CGFloat) contentScale sourceWidth: (int) sourceWidth
                          sourceHeight: (int) sourceHeight
{
	CGRect screen;
	if (_filter.display != nil)
		screen = _filter.display.frame;
	else if (_filter.contentRect.size.width > 0 && _filter.contentRect.size.height > 0)
		screen = _filter.contentRect; // a window, or what the portal said about the picked source
	else
		screen = CGRectMake(0, 0, sourceWidth, sourceHeight);
	CGRect content = CGRectMake(0, 0, screen.size.width, screen.size.height);
	CGFloat pixelsPerPoint = screen.size.width > 0 ? sourceWidth / screen.size.width : 1;
	CGFloat shown = content.size.width > 0 ? placed.size.width / content.size.width : 1;
	NSMutableDictionary *placement = [NSMutableDictionary dictionary];
	placement[SCStreamFrameInfoScaleFactor] = @(pixelsPerPoint);
	placement[SCStreamFrameInfoContentScale] = @(shown);
	placement[SCStreamFrameInfoContentRect] = rectDictionary(content);
	placement[SCStreamFrameInfoBoundingRect] = rectDictionary(content);
	placement[SCStreamFrameInfoScreenRect] = rectDictionary(screen);
	placement[SCStreamFrameInfoDirtyRects] = @[ rectDictionary(content) ];
	placement[SCStreamFrameInfoPresenterOverlayContentRect] = rectDictionary(CGRectMake(INFINITY, INFINITY, 0, 0));
	if (_filter.style == SCShareableContentStyleWindow)
		placement[SCStreamFrameInfoCornerRadius] = @0;
	return placement;
}

static double machSeconds(uint64_t ticks)
{
	static mach_timebase_info_data_t timebase;
	if (timebase.denom == 0)
		mach_timebase_info(&timebase);
	return (double) ticks * timebase.numer / timebase.denom / 1e9;
}

- (double) intervalSeconds
{
	CMTime interval;
	@synchronized (self) {
		interval = _interval;
	}
	return CMTIME_IS_VALID(interval) && CMTimeGetSeconds(interval) > 0 ? CMTimeGetSeconds(interval) : 1.0 / 60;
}

- (void) handOut: (CVPixelBufferRef) image placement: (NSDictionary *) placement status: (SCFrameStatus) status
{
	CMSampleBufferRef buffer = newSampleBuffer(image, [self infoWithStatus: status placement: placement]);
	if (buffer != NULL) {
		[self deliver: buffer];
		CFRelease(buffer);
	}
}

// A frame from the desktop. The outputs get at most one buffer per minimumFrameInterval, as on macOS (asked for
// 1/30 s, a stream there delivers one every 1/30 s): a frame that comes sooner waits as the pending one, replaced by
// any newer frame, and goes out at the next tick of the delivery clock. Handing out every frame the compositor
// sends (20 a second while something moves) to an application that asked for 3 made Microsoft Teams' shared
// screen fall further and further behind.
- (void) frame: (CVPixelBufferRef) image placed: (CGRect) placed scale: (CGFloat) scale sourceWidth: (int) sourceWidth
  sourceHeight: (int) sourceHeight
{
	NSDictionary *placement = [self placementForContent: placed scale: scale sourceWidth: sourceWidth sourceHeight: sourceHeight];
	uint64_t now = mach_absolute_time();
	double interval = [self intervalSeconds];
	BOOL now_ok;
	@synchronized (self) {
		[_lastPlacement release];
		_lastPlacement = [placement retain];
		_lastFrameTime = now;
		// the first frame, or one after a whole interval without a buffer, goes out at once
		now_ok = _lastDelivered == 0 || machSeconds(now - _lastDelivered) >= interval * 0.95;
		if (now_ok) {
			_lastDelivered = now;
			if (_pending) {
				CVPixelBufferRelease(_pending);
				_pending = NULL;
			}
		} else {
			if (_pending)
				CVPixelBufferRelease(_pending);
			_pending = CVPixelBufferRetain(image);
			[_pendingPlacement release];
			_pendingPlacement = [placement retain];
		}
	}
	if (now_ok)
		[self handOut: image placement: placement status: SCFrameStatusComplete];
}

// The delivery clock, every minimumFrameInterval: the pending frame if there is one; otherwise, for a display
// stream, a buffer without an image (status Idle), as macOS sends when nothing changed.
- (void) tick
{
	CVPixelBufferRef image = NULL;
	NSDictionary *placement = nil;
	BOOL idle = NO;
	uint64_t now = mach_absolute_time();
	double interval = [self intervalSeconds];
	@synchronized (self) {
		if (_pending) {
			image = _pending;
			_pending = NULL;
			placement = [_pendingPlacement autorelease];
			_pendingPlacement = nil;
			_lastDelivered = now;
		} else if (_filter.style == SCShareableContentStyleDisplay && _lastFrameTime != 0 &&
		           machSeconds(now - _lastDelivered) >= interval * 0.9) {
			idle = YES;
			placement = [[_lastPlacement retain] autorelease];
			_lastDelivered = now;
		}
	}
	if (image) {
		[self handOut: image placement: placement status: SCFrameStatusComplete];
		CVPixelBufferRelease(image);
	} else if (idle) {
		[self handOut: NULL placement: placement status: SCFrameStatusIdle];
	}
	if (getenv("DARLING_SCREENCAPTUREKIT_DEBUG")) {
		if (_statStart == 0)
			_statStart = now;
		else if (machSeconds(now - _statStart) >= 5) {
			double seconds = machSeconds(now - _statStart);
			int pending = 0;
			@synchronized (self) {
				for (SCKOutput *entry in _outputs)
					pending += entry->pending;
			}
			NSLog(@"ScreenCaptureKit: outputs took %.1f buffers/s, %.1f/s dropped (queue full), %d waiting",
			      _statDelivered / seconds, _statDropped / seconds, pending);
			_statDelivered = _statDropped = 0;
			_statStart = now;
		}
	}
	// follow a changed minimumFrameInterval
	if (fabs(interval - _timerSeconds) > 1e-6 && _idleTimer != NULL) {
		_timerSeconds = interval;
		dispatch_source_set_timer(_idleTimer, dispatch_time(DISPATCH_TIME_NOW, (int64_t) (interval * NSEC_PER_SEC)),
		                          (uint64_t) (interval * NSEC_PER_SEC), (uint64_t) (interval * NSEC_PER_SEC / 10));
	}
}

#pragma mark Starting and stopping

- (NSError *) startOnControlQueue
{
	if (_running)
		return SCKError(SCStreamErrorAttemptToStartStreamState, @"Failed to start a stream that is already running");

	SCKPortalSession *session = [_filter takePortalSession];
	SCKPortalStream *portalStream = _filter.portalStream;
	NSError *error = nil;
	if (session == nil) {
		BOOL window = _filter.style == SCShareableContentStyleWindow;
		session = [SCKPortalSession startWithSourceTypes: window ? SCKPortalSourceWindow : SCKPortalSourceMonitor
		                                  cursorEmbedded: _showsCursor
		                                           error: &error];
		if (session == nil)
			return error;
		portalStream = session.streams.firstObject;
	}
	_session = [session retain];
	if (getenv("DARLING_SCREENCAPTUREKIT_DEBUG")) {
		@synchronized (self) {
			NSLog(@"ScreenCaptureKit: stream asks for %zux%zu '%c%c%c%c' every %.4f s, queue depth %ld, cursor %d, scales to fit %d",
			      _width, _height, (char) (_pixelFormat >> 24), (char) (_pixelFormat >> 16), (char) (_pixelFormat >> 8),
			      (char) _pixelFormat, CMTimeGetSeconds(_interval), (long) _queueDepth, _showsCursor, _scalesToFit);
		}
	}

	SCKCapture *capture = [[SCKCapture alloc] initWithSession: session stream: portalStream
	                                                   window: _filter.style == SCShareableContentStyleWindow];
	size_t width, height;
	OSType pixelFormat;
	BOOL scalesToFit;
	@synchronized (self) {
		width = _width;
		height = _height;
		pixelFormat = _pixelFormat;
		scalesToFit = _scalesToFit;
	}
	[capture setWidth: width height: height pixelFormat: pixelFormat scalesToFit: scalesToFit];
	SCStream *stream = self; // not retained by the capture: the stream stops it before it goes away
	capture.stopHandler = ^{
		dispatch_async(stream->_control, ^{
			if (!stream->_running)
				return;
			[stream stopCaptureNow];
			if ([stream->_delegate respondsToSelector: @selector(stream:didStopWithError:)])
				[stream->_delegate stream: stream didStopWithError:
					SCKError(SCStreamErrorSystemStoppedStream, @"The stream was stopped by the system")];
		});
	};
	if (![capture startWithHandler: ^(CVPixelBufferRef image, CGRect placed, CGFloat scale, int sourceWidth, int sourceHeight) {
		[stream frame: image placed: placed scale: scale sourceWidth: sourceWidth sourceHeight: sourceHeight];
	} error: &error]) {
		[capture release];
		[_session close];
		[_session release];
		_session = nil;
		return error;
	}
	_capture = capture;
	_running = YES;

	// the delivery clock (see -frame:...): for every stream, so that a window stream is paced too
	double seconds = [self intervalSeconds];
	_timerSeconds = seconds;
	_idleTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
	                                    dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0));
	dispatch_source_set_timer(_idleTimer, dispatch_time(DISPATCH_TIME_NOW, (int64_t) (seconds * NSEC_PER_SEC)),
	                          (uint64_t) (seconds * NSEC_PER_SEC), (uint64_t) (seconds * NSEC_PER_SEC / 10));
	dispatch_source_set_event_handler(_idleTimer, ^{
		[stream tick];
	});
	dispatch_resume(_idleTimer);
	return nil;
}

- (void) stopCaptureNow
{
	if (_idleTimer != NULL) {
		dispatch_source_cancel(_idleTimer);
		dispatch_release(_idleTimer);
		_idleTimer = NULL;
	}
	[_capture stop];
	[_capture release];
	_capture = nil;
	[_session close];
	[_session release];
	_session = nil;
	_running = NO;
	@synchronized (self) {
		_lastFrameTime = 0;
		_lastDelivered = 0;
		if (_pending) {
			CVPixelBufferRelease(_pending);
			_pending = NULL;
		}
		[_pendingPlacement release];
		_pendingPlacement = nil;
	}
}

- (void) startCaptureWithCompletionHandler: (void (^)(NSError *)) completionHandler
{
	completionHandler = [completionHandler copy];
	[self retain];
	dispatch_async(_control, ^{
		NSError *error = [self startOnControlQueue];
		if (completionHandler)
			completionHandler(error);
		[completionHandler release];
		[self release];
	});
}

- (void) stopCaptureWithCompletionHandler: (void (^)(NSError *)) completionHandler
{
	completionHandler = [completionHandler copy];
	[self retain];
	dispatch_async(_control, ^{
		NSError *error = nil;
		if (_running)
			[self stopCaptureNow];
		else
			error = SCKError(SCStreamErrorAttemptToStopStreamState, @"Failed to stop a stream that is already stopped or does not exist");
		if (completionHandler)
			completionHandler(error);
		[completionHandler release];
		[self release];
	});
}

- (void) updateConfiguration: (SCStreamConfiguration *) streamConfig completionHandler: (void (^)(NSError *)) completionHandler
{
	[self takeConfiguration: streamConfig];
	if (getenv("DARLING_SCREENCAPTUREKIT_DEBUG"))
		NSLog(@"ScreenCaptureKit: stream updated to %zux%zu every %.4f s", streamConfig.width, streamConfig.height,
		      CMTimeGetSeconds(streamConfig.minimumFrameInterval));
	completeErrorLater(completionHandler, nil);
}

// Another screen or window: the desktop is asked again, unless the filter comes from the picker.
- (void) updateContentFilter: (SCContentFilter *) contentFilter completionHandler: (void (^)(NSError *)) completionHandler
{
	completionHandler = [completionHandler copy];
	[contentFilter retain];
	[self retain];
	dispatch_async(_control, ^{
		NSError *error = nil;
		BOOL wasRunning = _running;
		if (wasRunning)
			[self stopCaptureNow];
		[_filter release];
		_filter = contentFilter;
		if (wasRunning)
			error = [self startOnControlQueue];
		if (completionHandler)
			completionHandler(error);
		[completionHandler release];
		[self release];
	});
}

@end

#pragma mark - Screenshots

@implementation SCScreenshotConfiguration
@synthesize width = _width, height = _height, showsCursor = _showsCursor, sourceRect = _sourceRect,
	destinationRect = _destinationRect, ignoreShadows = _ignoreShadows, ignoreClipping = _ignoreClipping,
	includeChildWindows = _includeChildWindows, displayIntent = _displayIntent, dynamicRange = _dynamicRange,
	contentType = _contentType, fileURL = _fileURL;

- (void) dealloc
{
	[_contentType release];
	[_fileURL release];
	[super dealloc];
}

@end

@implementation SCScreenshotOutput
@synthesize sdrImage = _sdrImage, hdrImage = _hdrImage, fileURL = _fileURL;
@end

// An image of a BGRA pixel buffer, as macOS gives one: 8 bits per component, premultiplied alpha first.
static CGImageRef newImageFromPixelBuffer(CVPixelBufferRef buffer)
{
	CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
	size_t width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer);
	size_t stride = CVPixelBufferGetBytesPerRow(buffer);
	CFDataRef data = CFDataCreate(kCFAllocatorDefault, CVPixelBufferGetBaseAddress(buffer), stride * height);
	CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
	CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
	CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
	CGImageRef image = CGImageCreate(width, height, 8, 32, stride, space,
	                                 kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little, provider, NULL, false,
	                                 kCGRenderingIntentDefault);
	CGColorSpaceRelease(space);
	CGDataProviderRelease(provider);
	CFRelease(data);
	return image;
}

@implementation SCScreenshotManager

// One frame of a stream of the filter's content (the desktop's dialog asks what, unless the picker chose).
+ (void) captureImageWithFilter: (SCContentFilter *) contentFilter configuration: (SCStreamConfiguration *) config
              completionHandler: (void (^)(CGImageRef, NSError *)) completionHandler
{
	completionHandler = [completionHandler copy];
	[contentFilter retain];
	[config retain];
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		NSError *error = nil;
		SCKPortalSession *session = [contentFilter takePortalSession];
		SCKPortalStream *portalStream = contentFilter.portalStream;
		BOOL window = contentFilter.style == SCShareableContentStyleWindow;
		if (session == nil) {
			session = [SCKPortalSession startWithSourceTypes: window ? SCKPortalSourceWindow : SCKPortalSourceMonitor
			                                  cursorEmbedded: config.showsCursor
			                                           error: &error];
			portalStream = session.streams.firstObject;
		}
		__block CGImageRef image = NULL;
		if (session != nil) {
			dispatch_semaphore_t got = dispatch_semaphore_create(0);
			SCKCapture *capture = [[SCKCapture alloc] initWithSession: session stream: portalStream window: window];
			[capture setWidth: config.width height: config.height pixelFormat: kCVPixelFormatType_32BGRA scalesToFit: config.scalesToFit];
			__block BOOL taken = NO;
			if ([capture startWithHandler: ^(CVPixelBufferRef buffer, CGRect placed, CGFloat scale, int w, int h) {
				if (taken)
					return;
				taken = YES;
				image = newImageFromPixelBuffer(buffer);
				dispatch_semaphore_signal(got);
			} error: &error]) {
				if (dispatch_semaphore_wait(got, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC)))
					error = SCKError(SCStreamErrorFailedToStart, @"The screen cast stream sent no frame");
			}
			[capture stop];
			[capture release];
			dispatch_release(got);
			[session close];
		}
		if (completionHandler)
			completionHandler(image, image ? nil : error);
		if (image)
			CGImageRelease(image);
		[completionHandler release];
		[contentFilter release];
		[config release];
	});
}

+ (void) captureSampleBufferWithFilter: (SCContentFilter *) contentFilter configuration: (SCStreamConfiguration *) config
                     completionHandler: (void (^)(void *, NSError *)) completionHandler
{
	completeLater((void (^)(id, NSError *)) completionHandler, nil,
	              SCKError(SCStreamErrorInternalError, @"Sample buffer screenshots are not available"));
}

+ (void) captureImageInRect: (CGRect) rect completionHandler: (void (^)(CGImageRef, NSError *)) completionHandler
{
	completeLater((void (^)(id, NSError *)) completionHandler, nil,
	              SCKError(SCStreamErrorInternalError, @"Screenshots of a rectangle are not available"));
}

+ (void) captureScreenshotWithFilter: (SCContentFilter *) contentFilter configuration: (SCScreenshotConfiguration *) config
                   completionHandler: (void (^)(id, NSError *)) completionHandler
{
	completeLater(completionHandler, nil, SCKError(SCStreamErrorInternalError, @"Screenshot outputs are not available"));
}

+ (void) captureScreenshotWithRect: (CGRect) rect configuration: (SCScreenshotConfiguration *) config
                 completionHandler: (void (^)(id, NSError *)) completionHandler
{
	completeLater(completionHandler, nil, SCKError(SCStreamErrorInternalError, @"Screenshot outputs are not available"));
}

@end

#pragma mark - The picker

@implementation SCContentSharingPickerConfiguration
@synthesize allowedPickerModes = _allowedPickerModes, excludedWindowIDs = _excludedWindowIDs,
	excludedBundleIDs = _excludedBundleIDs, allowsChangingSelectedContent = _allowsChangingSelectedContent;

// macOS's defaults: every mode, and the content may be changed.
- (instancetype) init
{
	if (!(self = [super init]))
		return nil;
	_allowedPickerModes = SCContentSharingPickerModeSingleWindow | SCContentSharingPickerModeMultipleWindows |
	                      SCContentSharingPickerModeSingleApplication | SCContentSharingPickerModeMultipleApplications |
	                      SCContentSharingPickerModeSingleDisplay;
	_allowsChangingSelectedContent = YES;
	_excludedWindowIDs = [@[] retain];
	_excludedBundleIDs = [@[] retain];
	return self;
}

- (id) copyWithZone: (NSZone *) zone
{
	SCContentSharingPickerConfiguration *copy = [[[self class] allocWithZone: zone] init];
	copy.allowedPickerModes = _allowedPickerModes;
	copy.excludedWindowIDs = _excludedWindowIDs;
	copy.excludedBundleIDs = _excludedBundleIDs;
	copy.allowsChangingSelectedContent = _allowsChangingSelectedContent;
	return copy;
}

- (void) dealloc
{
	[_excludedWindowIDs release];
	[_excludedBundleIDs release];
	[super dealloc];
}
@end

@implementation SCContentSharingPicker {
	NSMutableArray *_observers;
	BOOL _presenting;
}
@synthesize defaultConfiguration = _defaultConfiguration, maximumStreamCount = _maximumStreamCount, active = _active;

+ (SCContentSharingPicker *) sharedPicker
{
	static SCContentSharingPicker *shared;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		shared = [[SCContentSharingPicker alloc] init];
	});
	return shared;
}

- (instancetype) init
{
	if (!(self = [super init]))
		return nil;
	_observers = [NSMutableArray new];
	_defaultConfiguration = [[SCContentSharingPickerConfiguration alloc] init];
	_maximumStreamCount = [@1 retain];
	return self;
}

- (void) addObserver: (id<SCContentSharingPickerObserver>) observer
{
	@synchronized (self) {
		if (observer != nil && ![_observers containsObject: observer])
			[_observers addObject: observer];
	}
}

- (void) removeObserver: (id<SCContentSharingPickerObserver>) observer
{
	@synchronized (self) {
		[_observers removeObject: observer];
	}
}

- (void) setConfiguration: (SCContentSharingPickerConfiguration *) pickerConfig forStream: (SCStream *) stream
{
}

- (void) present
{
	[self presentPickerForStream: nil usingContentStyle: SCShareableContentStyleNone];
}

- (void) presentPickerUsingContentStyle: (SCShareableContentStyle) contentStyle
{
	[self presentPickerForStream: nil usingContentStyle: contentStyle];
}

- (void) presentPickerForStream: (SCStream *) stream
{
	[self presentPickerForStream: stream usingContentStyle: SCShareableContentStyleNone];
}

// The desktop's dialog, offering windows and screens as the configuration's modes allow; the observers hear the
// outcome on the main queue.
- (void) presentPickerForStream: (SCStream *) stream usingContentStyle: (SCShareableContentStyle) contentStyle
{
	if (!_active) {
		NSLog(@"ScreenCaptureKit: the content sharing picker is presented while it is not active");
		return;
	}
	@synchronized (self) {
		if (_presenting)
			return;
		_presenting = YES;
	}
	SCContentSharingPickerMode modes = _defaultConfiguration.allowedPickerModes;
	uint32_t types = 0;
	if (contentStyle == SCShareableContentStyleWindow || contentStyle == SCShareableContentStyleApplication)
		types = SCKPortalSourceWindow;
	else if (contentStyle == SCShareableContentStyleDisplay)
		types = SCKPortalSourceMonitor;
	else {
		if (modes & (SCContentSharingPickerModeSingleWindow | SCContentSharingPickerModeMultipleWindows |
		             SCContentSharingPickerModeSingleApplication | SCContentSharingPickerModeMultipleApplications))
			types |= SCKPortalSourceWindow;
		if (modes & SCContentSharingPickerModeSingleDisplay)
			types |= SCKPortalSourceMonitor;
	}
	if (types == 0)
		types = SCKPortalSourceMonitor | SCKPortalSourceWindow;

	[stream retain];
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		NSError *error = nil;
		SCKPortalSession *session = [SCKPortalSession startWithSourceTypes: types cursorEmbedded: YES error: &error];
		SCContentFilter *filter = session ? [[SCContentFilter alloc] initWithPortalSession: session
		                                                                            stream: session.streams.firstObject]
		                                  : nil;
		dispatch_async(dispatch_get_main_queue(), ^{
			NSArray *observers;
			@synchronized (self) {
				_presenting = NO;
				observers = [[_observers copy] autorelease];
			}
			for (id<SCContentSharingPickerObserver> observer in observers) {
				if (filter != nil)
					[observer contentSharingPicker: self didUpdateWithFilter: filter forStream: stream];
				else if (error.code == SCStreamErrorUserDeclined)
					[observer contentSharingPicker: self didCancelForStream: stream];
				else
					[observer contentSharingPickerStartDidFailWithError: error];
			}
			[filter release];
			[stream release];
		});
	});
}

- (void) dealloc
{
	[_observers release];
	[_defaultConfiguration release];
	[_maximumStreamCount release];
	[super dealloc];
}

@end
