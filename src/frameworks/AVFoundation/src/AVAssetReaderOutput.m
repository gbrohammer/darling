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
#import "AVAssetReaderPrivate.h"
#import <darling-stub-forwarding.h>

@implementation AVAssetReaderOutput

- (instancetype)init
{
    if ((self = [super init])) {
        _outputPriv = [[AVAssetReaderOutputInternal alloc] init];
        _outputPriv->alwaysCopiesSampleData = YES;
    }
    return self;
}

- (void)dealloc
{
    [_outputPriv release];
    [super dealloc];
}

- (AVAssetReaderOutputInternal *)_outputInternal { return _outputPriv; }

- (AVMediaType)mediaType { return nil; }

- (BOOL)alwaysCopiesSampleData { return _outputPriv->alwaysCopiesSampleData; }

// Every sample buffer is made for the caller, so it may be changed either way.
- (void)setAlwaysCopiesSampleData:(BOOL)alwaysCopiesSampleData
{
    _outputPriv->alwaysCopiesSampleData = alwaysCopiesSampleData;
}

- (BOOL)supportsRandomAccess { return _outputPriv->supportsRandomAccess; }

- (void)setSupportsRandomAccess:(BOOL)supportsRandomAccess
{
    _outputPriv->supportsRandomAccess = supportsRandomAccess;
}

- (CMSampleBufferRef)copyNextSampleBuffer
{
    [NSException raise:NSInvalidArgumentException format:@"*** -[%@ copyNextSampleBuffer] is not implemented by this output", [self class]];
    return NULL;
}

- (void)resetForReadingTimeRanges:(NSArray<NSValue *> *)timeRanges
{
    // Not implemented: no known application reads time ranges again.
    NSLog(@"AVFoundation: -[AVAssetReaderOutput resetForReadingTimeRanges:] is not implemented; the output stays at its end");
}

- (void)markConfigurationAsFinal
{
}

- (BOOL)_startReadingAsset:(AVAsset *)asset timeRange:(CMTimeRange)timeRange error:(NSError **)outError
{
    return YES;
}

- (void)_stopReading
{
}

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
