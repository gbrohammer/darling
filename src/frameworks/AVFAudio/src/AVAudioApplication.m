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

#import <AVFAudio/AVAudioApplication.h>
#import <CoreAudio/CoreAudio.h>

// The names as observed on macOS 27.2.1.
NSNotificationName const AVAudioApplicationInputMuteStateChangeNotification = @"AVAudioApplicationInputMuteStateChangeNotification";
NSString *const AVAudioApplicationMuteStateKey = @"AVAudioApplicationMuteStateKey";

// Darling has no consent database to ask: recording is granted when there is an input
// device to record from, and denied when there is none, as AVCaptureDevice decides it.
static BOOL hasDefaultInputDevice(void)
{
	AudioDeviceID device = kAudioObjectUnknown;
	UInt32 size = sizeof(device);
	AudioObjectPropertyAddress address = {
		kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain
	};
	return AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, &size, &device) == noErr
		&& device != kAudioObjectUnknown;
}

@implementation AVAudioApplication
{
	BOOL _inputMuted;
	BOOL (^_muteHandler)(BOOL);
}

+ (AVAudioApplication *)sharedInstance
{
	static AVAudioApplication *shared;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		shared = [[super allocWithZone:NULL] init];
	});
	return shared;
}

- (void)dealloc
{
	[_muteHandler release];
	[super dealloc];
}

- (BOOL)isInputMuted
{
	@synchronized (self) {
		return _inputMuted;
	}
}

// As on macOS 27.2.1: muting needs a mute state change handler first, and fails with
// paramErr (-50) without one; the app's own change posts no notification (the
// notification is for changes from outside the app, which Darling has none of).
- (BOOL)setInputMuted:(BOOL)muted error:(NSError **)outError
{
	@synchronized (self) {
		if (_muteHandler == nil) {
			if (outError)
				*outError = [NSError errorWithDomain:NSOSStatusErrorDomain code:-50 userInfo:nil];
			return NO;
		}
		_inputMuted = muted;
	}
	return YES;
}

// The handler is for mute requests from outside the app (a headset button, for example);
// Darling has no such source, so it is kept but never called.
- (BOOL)setInputMuteStateChangeHandler:(BOOL (^)(BOOL))inputMuteHandler error:(NSError **)outError
{
	@synchronized (self) {
		[_muteHandler release];
		_muteHandler = [inputMuteHandler copy];
	}
	return YES;
}

- (AVAudioApplicationRecordPermission)recordPermission
{
	return hasDefaultInputDevice() ? AVAudioApplicationRecordPermissionGranted : AVAudioApplicationRecordPermissionDenied;
}

+ (void)requestRecordPermissionWithCompletionHandler:(void (^)(BOOL granted))response
{
	BOOL granted = [[self sharedInstance] recordPermission] == AVAudioApplicationRecordPermissionGranted;
	// Like the other permission requests, the answer comes on another queue, never inside the call.
	void (^copied)(BOOL) = [response copy];
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
		copied(granted);
		[copied release];
	});
}

@end
