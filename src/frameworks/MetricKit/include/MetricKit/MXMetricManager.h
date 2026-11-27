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

@class MXMetricPayload, MXDiagnosticPayload;

@protocol MXMetricManagerSubscriber <NSObject>
@optional
- (void)didReceiveMetricPayloads:(NSArray<MXMetricPayload *> *)payloads;
- (void)didReceiveDiagnosticPayloads:(NSArray<MXDiagnosticPayload *> *)payloads;
@end

// The system's daily reports of the app's metrics and diagnostics, delivered to subscribers.
@interface MXMetricManager : NSObject

@property (class, readonly, strong) MXMetricManager *sharedManager;
@property (readonly, strong) NSArray<MXMetricPayload *> *pastPayloads;
@property (readonly, strong) NSArray<MXDiagnosticPayload *> *pastDiagnosticPayloads;

- (void)addSubscriber:(id<MXMetricManagerSubscriber>)subscriber;
- (void)removeSubscriber:(id<MXMetricManagerSubscriber>)subscriber;

@end

// One bucket of a histogram in a payload.
@interface MXHistogramBucket<UnitType: NSUnit *> : NSObject <NSSecureCoding>
@property (readonly, strong) NSMeasurement<UnitType> *bucketStart;
@property (readonly, strong) NSMeasurement<UnitType> *bucketEnd;
@property (readonly) NSUInteger bucketCount;
@end

NS_ASSUME_NONNULL_END
