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
#import "AVPlaybackPrivate.h"
#import "AVPlaybackEngine.h"
#import <AVFoundation/AVError.h>
#import <darling-stub-forwarding.h>

// The status macOS gives when an asset's media cannot be read (its format reader failed).
static const OSStatus kFormatReaderFailed = -17913;

NSError *AVAssetReaderMakeError(NSInteger code, OSStatus underlying, NSURL *URL)
{
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    info[NSLocalizedDescriptionKey] = @"The operation could not be completed";
    info[NSLocalizedFailureReasonErrorKey] = [NSString stringWithFormat:@"An unknown error occurred (%d)", (int)underlying];
    info[NSUnderlyingErrorKey] = [NSError errorWithDomain:NSOSStatusErrorDomain code:underlying userInfo:nil];
    if (URL)
        info[NSURLErrorKey] = URL;
    return [NSError errorWithDomain:AVFoundationErrorDomain code:code userInfo:info];
}

@implementation AVAssetReader

+ (instancetype)assetReaderWithAsset:(AVAsset *)asset error:(NSError **)outError
{
    return [[[self alloc] initWithAsset:asset error:outError] autorelease];
}

- (instancetype)initWithAsset:(AVAsset *)asset error:(NSError **)outError
{
    if (outError)
        *outError = nil;
    if (!asset) {
        [self release];
        [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetReader initWithAsset:error:] invalid parameter not satisfying: asset != nil"];
        return nil;
    }
    if (!(self = [super init]))
        return nil;
    _priv = [[AVAssetReaderInternal alloc] init];
    _priv->asset = [asset retain];
    _priv->status = AVAssetReaderStatusUnknown;
    _priv->timeRange = CMTimeRangeMake(kCMTimeZero, kCMTimePositiveInfinity);
    _priv->outputs = [[NSMutableArray alloc] init];

    // As on macOS, there is no reader for a file whose media cannot be read.
    NSURL *URL = [asset _internal]->URL;
    if ([URL isFileURL]) {
        AVPEMedia *media = AVPEMediaOpen([[URL path] fileSystemRepresentation]);
        if (!media) {
            if (outError)
                *outError = AVAssetReaderMakeError(AVAssetReaderErrorUnknown, kFormatReaderFailed, URL);
            [self release];
            return nil;
        }
        AVPEMediaClose(media);
    }
    return self;
}

- (void)dealloc
{
    // The outputs may outlive the reader; they stop reading with it.
    for (AVAssetReaderOutput *output in _priv->outputs) {
        [output _stopReading];
        [output _outputInternal]->reader = nil;
    }
    [_priv release];
    [super dealloc];
}

- (AVAsset *)asset { return _priv->asset; }

- (AVAssetReaderStatus)status
{
    @synchronized (self) {
        return _priv->status;
    }
}

- (NSError *)error
{
    @synchronized (self) {
        return [[_priv->error retain] autorelease];
    }
}

- (CMTimeRange)timeRange
{
    @synchronized (self) {
        return _priv->timeRange;
    }
}

- (void)setTimeRange:(CMTimeRange)timeRange
{
    @synchronized (self) {
        if (_priv->status != AVAssetReaderStatusUnknown)
            [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetReader setTimeRange:] cannot be called after reading has started"];
        if (!CMTIME_IS_NUMERIC(timeRange.start) || !CMTIME_IS_VALID(timeRange.duration) || CMTimeCompare(timeRange.start, kCMTimeZero) < 0)
            [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetReader setTimeRange:] invalid time range"];
        _priv->timeRange = timeRange;
    }
}

- (NSArray<AVAssetReaderOutput *> *)outputs
{
    @synchronized (self) {
        return [[_priv->outputs copy] autorelease];
    }
}

- (BOOL)canAddOutput:(AVAssetReaderOutput *)output
{
    if (!output)
        return NO;
    @synchronized (self) {
        return _priv->status == AVAssetReaderStatusUnknown && [output _outputInternal]->reader == nil;
    }
}

- (void)addOutput:(AVAssetReaderOutput *)output
{
    if (!output)
        [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetReader addOutput:] invalid parameter not satisfying: output != nil"];
    @synchronized (self) {
        if (_priv->status != AVAssetReaderStatusUnknown)
            [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetReader addOutput:] cannot add an output after reading has started"];
        if ([output _outputInternal]->reader != nil)
            [NSException raise:NSInternalInconsistencyException format:@"The receiver cannot already be attached to an AVAssetReader."];
        [output _outputInternal]->reader = self;
        [_priv->outputs addObject:output];
    }
}

- (BOOL)startReading
{
    NSArray *outputs;
    CMTimeRange range;
    @synchronized (self) {
        if (_priv->status != AVAssetReaderStatusUnknown)
            [NSException raise:NSInternalInconsistencyException format:@"*** -[AVAssetReader startReading] cannot be called again after reading has already started"];
        outputs = [[_priv->outputs copy] autorelease];
        range = _priv->timeRange;
        // Without outputs there is nothing to read (as macOS).
        _priv->status = outputs.count ? AVAssetReaderStatusReading : AVAssetReaderStatusCompleted;
    }

    NSError *failure = nil;
    for (AVAssetReaderOutput *output in outputs) {
        if (![output _startReadingAsset:_priv->asset timeRange:range error:&failure])
            break;
    }
    if (!failure)
        return YES;

    for (AVAssetReaderOutput *output in outputs)
        [output _stopReading];
    @synchronized (self) {
        if (_priv->status == AVAssetReaderStatusReading) {
            _priv->status = AVAssetReaderStatusFailed;
            [_priv->error release];
            _priv->error = [failure retain];
        }
    }
    return NO;
}

- (void)cancelReading
{
    NSArray *outputs;
    @synchronized (self) {
        if (_priv->status != AVAssetReaderStatusUnknown && _priv->status != AVAssetReaderStatusReading)
            return;
        _priv->status = AVAssetReaderStatusCancelled;
        outputs = [[_priv->outputs copy] autorelease];
    }
    for (AVAssetReaderOutput *output in outputs)
        [output _stopReading];
}

- (void)_outputDidFinish:(AVAssetReaderOutput *)output
{
    @synchronized (self) {
        // Each output reports its end once; the reader is done when all of them have.
        if (_priv->status == AVAssetReaderStatusReading) {
            NSUInteger finished = 0;
            for (AVAssetReaderOutput *o in _priv->outputs) {
                if ([o _outputInternal]->finished)
                    finished++;
            }
            if (finished == _priv->outputs.count)
                _priv->status = AVAssetReaderStatusCompleted;
        }
    }
}

- (void)_outputDidFail:(AVAssetReaderOutput *)output error:(NSError *)error
{
    @synchronized (self) {
        if (_priv->status == AVAssetReaderStatusReading) {
            _priv->status = AVAssetReaderStatusFailed;
            [_priv->error release];
            _priv->error = [error retain];
        }
    }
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
