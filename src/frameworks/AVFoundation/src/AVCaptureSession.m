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

#import "AVCaptureCameraInternal.h"

// The frame size a preset stands for, or 0 for the presets that leave the device's format alone.
static void presetSize(AVCaptureSessionPreset preset, int *width, int *height)
{
	static const struct { const AVCaptureSessionPreset *preset; int width, height; } sizes[] = {
		{&AVCaptureSessionPreset3840x2160, 3840, 2160}, {&AVCaptureSessionPreset1920x1080, 1920, 1080},
		{&AVCaptureSessionPreset1280x720, 1280, 720}, {&AVCaptureSessionPreset960x540, 960, 540},
		{&AVCaptureSessionPreset640x480, 640, 480}, {&AVCaptureSessionPreset352x288, 352, 288},
		{&AVCaptureSessionPreset320x240, 320, 240},
	};
	*width = *height = 0;
	for (size_t i = 0; i < sizeof(sizes) / sizeof(sizes[0]); i++) {
		if ([preset isEqualToString: *sizes[i].preset]) {
			*width = sizes[i].width;
			*height = sizes[i].height;
		}
	}
}

@implementation AVCaptureSession {
	NSMutableArray<AVCaptureInput *> *_inputs;
	NSMutableArray<AVCaptureOutput *> *_outputs;
	NSMutableArray<AVCaptureConnection *> *_connections;
	AVCaptureSessionPreset _sessionPreset;
	BOOL _running;
	NSInteger _configurationDepth;
	BOOL _needsRestart;
}

- (instancetype) init {
	if (!(self = [super init]))
		return nil;
	_inputs = [NSMutableArray new];
	_outputs = [NSMutableArray new];
	_connections = [NSMutableArray new];
	_sessionPreset = [AVCaptureSessionPresetHigh copy];
	[[NSNotificationCenter defaultCenter] addObserver: self selector: @selector(_deviceFormatChanged:)
	                                             name: AVCaptureDeviceActiveFormatDidChangeInternalNotification object: nil];
	return self;
}

- (void) dealloc {
	[[NSNotificationCenter defaultCenter] removeObserver: self];
	if (_running) {
		for (AVCaptureOutput *output in _outputs)
			[output _stopCapturing];
	}
	for (AVCaptureConnection *connection in _connections)
		[connection.output _removeConnection: connection];
	[_inputs release];
	[_outputs release];
	[_connections release];
	[_sessionPreset release];
	[super dealloc];
}

- (NSArray<AVCaptureInput *> *) inputs {
	@synchronized (self) {
		return [[_inputs copy] autorelease];
	}
}

- (NSArray<AVCaptureOutput *> *) outputs {
	@synchronized (self) {
		return [[_outputs copy] autorelease];
	}
}

- (NSArray<AVCaptureConnection *> *) connections {
	@synchronized (self) {
		return [[_connections copy] autorelease];
	}
}

- (AVCaptureSessionPreset) sessionPreset {
	@synchronized (self) {
		return [[_sessionPreset retain] autorelease];
	}
}

- (BOOL) canSetSessionPreset: (AVCaptureSessionPreset) preset {
	return preset != nil;
}

// A preset with a size makes the devices of the session capture at that size where they can.
- (void) setSessionPreset: (AVCaptureSessionPreset) preset {
	@synchronized (self) {
		[_sessionPreset release];
		_sessionPreset = [preset copy];
	}
	int width, height;
	presetSize(preset, &width, &height);
	if (width == 0)
		return;
	for (AVCaptureInput *input in [self inputs]) {
		if (![input isKindOfClass: [AVCaptureDeviceInput class]])
			continue;
		AVCaptureDevice *device = [(AVCaptureDeviceInput *) input device];
		for (AVCaptureDeviceFormat *format in device.formats) {
			if ([format _mode].width == width && [format _mode].height == height) {
				[device lockForConfiguration: NULL];
				device.activeFormat = format;
				[device unlockForConfiguration];
				break;
			}
		}
	}
}

- (BOOL) isRunning {
	@synchronized (self) {
		return _running;
	}
}

- (BOOL) isInterrupted {
	return NO;
}

#pragma mark Inputs, outputs and connections

static NSArray<AVCaptureInputPort *> *portsOfType(AVCaptureInput *input, AVMediaType mediaType)
{
	NSMutableArray *ports = [NSMutableArray array];
	for (AVCaptureInputPort *port in input.ports) {
		if ([port.mediaType isEqualToString: mediaType])
			[ports addObject: port];
	}
	return ports;
}

// An output that takes video and has no connection yet is connected to the input's video ports.
- (void) _connectInput: (AVCaptureInput *) input output: (AVCaptureOutput *) output {
	if (![output _acceptsMediaType: AVMediaTypeVideo] || [output connectionWithMediaType: AVMediaTypeVideo] != nil)
		return;
	NSArray *ports = portsOfType(input, AVMediaTypeVideo);
	if ([ports count] == 0)
		return;
	AVCaptureConnection *connection = [[AVCaptureConnection alloc] initWithInputPorts: ports output: output];
	[output _addConnection: connection];
	[_connections addObject: connection];
	[connection release];
}

- (BOOL) canAddInput: (AVCaptureInput *) input {
	@synchronized (self) {
		return input != nil && ![_inputs containsObject: input];
	}
}

- (void) addInput: (AVCaptureInput *) input {
	if (![self canAddInput: input])
		[NSException raise: NSInvalidArgumentException format: @"Cannot add input %@ to the session", input];
	@synchronized (self) {
		[_inputs addObject: input];
		for (AVCaptureOutput *output in _outputs)
			[self _connectInput: input output: output];
	}
	[self _configurationChanged];
}

- (void) removeInput: (AVCaptureInput *) input {
	@synchronized (self) {
		if (![_inputs containsObject: input])
			return;
		for (AVCaptureConnection *connection in [[_connections copy] autorelease]) {
			if ([[connection.inputPorts firstObject] input] == input) {
				[connection.output _stopCapturing];
				[connection.output _removeConnection: connection];
				[_connections removeObjectIdenticalTo: connection];
			}
		}
		[_inputs removeObjectIdenticalTo: input];
	}
	[self _configurationChanged];
}

- (BOOL) canAddOutput: (AVCaptureOutput *) output {
	@synchronized (self) {
		return output != nil && ![_outputs containsObject: output];
	}
}

- (void) addOutput: (AVCaptureOutput *) output {
	if (![self canAddOutput: output])
		[NSException raise: NSInvalidArgumentException format: @"Cannot add output %@ to the session", output];
	@synchronized (self) {
		[_outputs addObject: output];
		for (AVCaptureInput *input in _inputs)
			[self _connectInput: input output: output];
	}
	[self _configurationChanged];
}

- (void) removeOutput: (AVCaptureOutput *) output {
	[output _stopCapturing];
	@synchronized (self) {
		for (AVCaptureConnection *connection in [[_connections copy] autorelease]) {
			if (connection.output == output) {
				[output _removeConnection: connection];
				[_connections removeObjectIdenticalTo: connection];
			}
		}
		[_outputs removeObjectIdenticalTo: output];
	}
}

#pragma mark Running

- (void) beginConfiguration {
	@synchronized (self) {
		_configurationDepth++;
	}
}

- (void) commitConfiguration {
	BOOL restart = NO;
	@synchronized (self) {
		if (_configurationDepth > 0 && --_configurationDepth == 0) {
			restart = _needsRestart && _running;
			_needsRestart = NO;
		}
	}
	if (restart)
		[self _restartOutputs];
}

// Inputs, outputs or a device's format changed: a running session applies it now, or when the
// configuration is committed.
- (void) _configurationChanged {
	BOOL restart;
	@synchronized (self) {
		if (!_running)
			return;
		if (_configurationDepth > 0) {
			_needsRestart = YES;
			return;
		}
		restart = YES;
	}
	if (restart)
		[self _restartOutputs];
}

- (void) _deviceFormatChanged: (NSNotification *) notification {
	for (AVCaptureInput *input in [self inputs]) {
		if ([input isKindOfClass: [AVCaptureDeviceInput class]] && [(AVCaptureDeviceInput *) input device] == notification.object) {
			[self _configurationChanged];
			return;
		}
	}
}

- (void) _restartOutputs {
	for (AVCaptureOutput *output in [self outputs]) {
		[output _stopCapturing];
		[output _startCapturing];
	}
}

// As on macOS 27.2.1: observers of "running" hear the change on the thread that starts or stops the session,
// before the call returns; AVCaptureSessionDidStart/StopRunningNotification is posted afterwards, on the main
// thread. Microsoft Teams' capturer takes frames only once it has heard that its session runs.
static void postOnMainThread(NSString *name, AVCaptureSession *session) {
	[session retain];
	dispatch_async(dispatch_get_main_queue(), ^{
		[[NSNotificationCenter defaultCenter] postNotificationName: name object: session];
		[session release];
	});
}

- (void) startRunning {
	@synchronized (self) {
		if (_running)
			return;
	}
	// DARLING_AVFOUNDATION_TRACE_DELEGATE=<seconds> also logs the messages of the seconds (3 by default) after a
	// session starts (how the app hears of it, what it does with the camera).
	if (getenv("DARLING_AVFOUNDATION_TRACE_DELEGATE")) {
		extern void instrumentObjcMessageSends(BOOL flag);
		// The value is the number of seconds to log (3 when it is not a number).
		int seconds = atoi(getenv("DARLING_AVFOUNDATION_TRACE_DELEGATE"));
		if (seconds <= 0)
			seconds = 3;
		instrumentObjcMessageSends(YES);
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t) seconds * NSEC_PER_SEC), dispatch_get_global_queue(0, 0), ^{
			instrumentObjcMessageSends(NO);
		});
	}
	[self willChangeValueForKey: @"running"];
	@synchronized (self) {
		_running = YES;
	}
	[self didChangeValueForKey: @"running"];
	for (AVCaptureOutput *output in [self outputs])
		[output _startCapturing];
	postOnMainThread(AVCaptureSessionDidStartRunningNotification, self);
}

- (void) stopRunning {
	@synchronized (self) {
		if (!_running)
			return;
	}
	[self willChangeValueForKey: @"running"];
	@synchronized (self) {
		_running = NO;
	}
	[self didChangeValueForKey: @"running"];
	for (AVCaptureOutput *output in [self outputs])
		[output _stopCapturing];
	postOnMainThread(AVCaptureSessionDidStopRunningNotification, self);
}

@end
