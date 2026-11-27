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

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, AVAudioApplicationRecordPermission) {
	AVAudioApplicationRecordPermissionUndetermined = 'undt',
	AVAudioApplicationRecordPermissionDenied = 'deny',
	AVAudioApplicationRecordPermissionGranted = 'grnt',
};

// Posted when the app's audio input is muted or unmuted; the new state is an NSNumber
// (BOOL) under AVAudioApplicationMuteStateKey.
extern NSNotificationName const AVAudioApplicationInputMuteStateChangeNotification;
extern NSString *const AVAudioApplicationMuteStateKey;

// The audio state of the whole application.
@interface AVAudioApplication : NSObject

+ (AVAudioApplication *)sharedInstance;
- (instancetype)init NS_UNAVAILABLE;

@property (readonly, getter=isInputMuted) BOOL inputMuted;
- (BOOL)setInputMuted:(BOOL)muted error:(NSError **)outError;
- (BOOL)setInputMuteStateChangeHandler:(nullable BOOL (^)(BOOL inputShouldBeMuted))inputMuteHandler error:(NSError **)outError;

@property (readonly) AVAudioApplicationRecordPermission recordPermission;
+ (void)requestRecordPermissionWithCompletionHandler:(void (^)(BOOL granted))response;

@end

NS_ASSUME_NONNULL_END
