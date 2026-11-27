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

#import <MetricKit/MXMetricManager.h>

// Darling collects no metrics or diagnostics, so there are no payloads: the past ones are
// empty and subscribers are kept but never called.
@implementation MXMetricManager
{
	NSHashTable *_subscribers;
}

+ (MXMetricManager *)sharedManager
{
	static MXMetricManager *manager;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		manager = [[self alloc] init];
	});
	return manager;
}

- (instancetype)init
{
	self = [super init];
	if (self != nil)
		_subscribers = [[NSHashTable weakObjectsHashTable] retain];
	return self;
}

- (void)dealloc
{
	[_subscribers release];
	[super dealloc];
}

- (NSArray *)pastPayloads
{
	return @[];
}

- (NSArray *)pastDiagnosticPayloads
{
	return @[];
}

- (void)addSubscriber:(id<MXMetricManagerSubscriber>)subscriber
{
	@synchronized (self) {
		[_subscribers addObject:subscriber];
	}
}

- (void)removeSubscriber:(id<MXMetricManagerSubscriber>)subscriber
{
	@synchronized (self) {
		[_subscribers removeObject:subscriber];
	}
}

@end

// Only payloads hold buckets, and there are none, so a bucket is only ever decoded.
@implementation MXHistogramBucket
{
	NSMeasurement *_bucketStart;
	NSMeasurement *_bucketEnd;
	NSUInteger _bucketCount;
}

@synthesize bucketStart = _bucketStart, bucketEnd = _bucketEnd, bucketCount = _bucketCount;

+ (BOOL)supportsSecureCoding
{
	return YES;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
	[coder encodeObject:_bucketStart forKey:@"bucketStart"];
	[coder encodeObject:_bucketEnd forKey:@"bucketEnd"];
	[coder encodeInteger:(NSInteger) _bucketCount forKey:@"bucketCount"];
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
	self = [super init];
	if (self != nil) {
		_bucketStart = [[coder decodeObjectOfClass:[NSMeasurement class] forKey:@"bucketStart"] retain];
		_bucketEnd = [[coder decodeObjectOfClass:[NSMeasurement class] forKey:@"bucketEnd"] retain];
		_bucketCount = (NSUInteger) [coder decodeIntegerForKey:@"bucketCount"];
	}
	return self;
}

- (void)dealloc
{
	[_bucketStart release];
	[_bucketEnd release];
	[super dealloc];
}

@end
