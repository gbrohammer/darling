/*
 This file is part of Darling.

 Copyright (C) 2017 Lubos Dolezel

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

#include <Foundation/Foundation.h>
#include <AVFoundation/AVMediaFormat.h>
#include <CoreMedia/CMTime.h>

typedef NS_ENUM(NSInteger, AVAuthorizationStatus) {
	AVAuthorizationStatusNotDetermined = 0,
	AVAuthorizationStatusRestricted = 1,
	AVAuthorizationStatusDenied = 2,
	AVAuthorizationStatusAuthorized = 3,
};

extern NSString *const AVCaptureDeviceTypeBuiltInWideAngleCamera;
extern NSString *const AVCaptureDeviceTypeBuiltInTelephotoCamera;
extern NSString *const AVCaptureDeviceTypeBuiltInUltraWideCamera;
extern NSString *const AVCaptureDeviceTypeBuiltInDualCamera;
extern NSString *const AVCaptureDeviceTypeBuiltInDualWideCamera;
extern NSString *const AVCaptureDeviceTypeBuiltInTripleCamera;
extern NSString *const AVCaptureDeviceTypeBuiltInTrueDepthCamera;
extern NSString *const AVCaptureDeviceTypeBuiltInLiDARDepthCamera;
extern NSString *const AVCaptureDeviceTypeBuiltInMicrophone;
extern NSString *const AVCaptureDeviceTypeMicrophone;
extern NSString *const AVCaptureDeviceTypeExternalUnknown;
extern NSString *const AVCaptureDeviceTypeExternal;
extern NSString *const AVCaptureDeviceTypeContinuityCamera;
extern NSString *const AVCaptureDeviceTypeDeskViewCamera;

typedef NSString *AVCaptureDeviceType;

typedef NS_ENUM(NSInteger, AVCaptureDevicePosition) {
	AVCaptureDevicePositionUnspecified = 0,
	AVCaptureDevicePositionBack = 1,
	AVCaptureDevicePositionFront = 2,
};

@class AVCaptureDeviceFormat;

@interface AVCaptureDevice : NSObject

+ (NSArray<AVCaptureDevice *> *)devices;
+ (NSArray<AVCaptureDevice *> *)devicesWithMediaType:(AVMediaType)mediaType;
+ (AVCaptureDevice*)defaultDeviceWithMediaType:(AVMediaType)mediaType;
+ (AVCaptureDevice *)deviceWithUniqueID:(NSString *)deviceUniqueID;

+ (AVAuthorizationStatus)authorizationStatusForMediaType:(AVMediaType)mediaType;
+ (void)requestAccessForMediaType:(AVMediaType)mediaType completionHandler:(void (^)(BOOL granted))handler;

@property (readonly) NSString *uniqueID;
@property (readonly) NSString *modelID;
@property (readonly) NSString *localizedName;
@property (readonly) NSString *manufacturer;
@property (readonly) int32_t transportType;
@property (readonly) AVCaptureDeviceType deviceType;
@property (readonly) AVCaptureDevicePosition position;
@property (readonly, getter=isConnected) BOOL connected;
@property (readonly, getter=isSuspended) BOOL suspended;
@property (readonly, getter=isInUseByAnotherApplication) BOOL inUseByAnotherApplication;
@property (readonly) NSArray<AVCaptureDeviceFormat *> *formats;
@property (retain) AVCaptureDeviceFormat *activeFormat;
@property CMTime activeVideoMinFrameDuration;
@property CMTime activeVideoMaxFrameDuration;
- (BOOL)hasMediaType:(AVMediaType)mediaType;
- (BOOL)supportsAVCaptureSessionPreset:(NSString *)preset;
- (BOOL)lockForConfiguration:(NSError **)outError;
- (void)unlockForConfiguration;

@end

@interface AVCaptureDeviceDiscoverySession : NSObject
+ (instancetype)discoverySessionWithDeviceTypes:(NSArray<AVCaptureDeviceType> *)deviceTypes
                                      mediaType:(AVMediaType)mediaType
                                       position:(AVCaptureDevicePosition)position;
@property (readonly) NSArray<AVCaptureDevice *> *devices;
@end
