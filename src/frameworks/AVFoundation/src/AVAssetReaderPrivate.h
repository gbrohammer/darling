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

#ifndef AVAssetReaderPrivate_h
#define AVAssetReaderPrivate_h

// Private interfaces between AVAssetReader and its outputs.

#import <AVFoundation/AVAssetReader.h>
#import <AVFoundation/AVAssetReaderInternal.h>
#import <AVFoundation/AVAssetReaderOutput.h>
#import <AVFoundation/AVAssetReaderOutputInternal.h>
#import <AVFoundation/AVAssetReaderTrackOutput.h>
#import <AVFoundation/AVAssetReaderTrackOutputInternal.h>

// AVFoundationErrorDomain codes, as AVError.h on macOS names them.
enum {
    AVAssetReaderErrorUnknown = -11800,
    AVAssetReaderErrorDecodeFailed = -11821,
    AVAssetReaderErrorFileFormatNotRecognized = -11828,
};

// An AVFoundationErrorDomain error with an NSOSStatusErrorDomain error under it, as macOS reports them.
NSError *AVAssetReaderMakeError(NSInteger code, OSStatus underlying, NSURL *URL);

@interface AVAssetReader (AVAssetReaderPrivate)
// Called by an output while it holds its own lock: it read to its end, or failed. The reader never
// calls into its outputs while it holds its own.
- (void)_outputDidFinish:(AVAssetReaderOutput *)output;
- (void)_outputDidFail:(AVAssetReaderOutput *)output error:(NSError *)error;
@end

@interface AVAssetReaderOutput (AVAssetReaderPrivate)
- (AVAssetReaderOutputInternal *)_outputInternal;
// Prepares reading the asset's media from the start of the time range. NO and an error if it cannot.
- (BOOL)_startReadingAsset:(AVAsset *)asset timeRange:(CMTimeRange)timeRange error:(NSError **)outError;
// Reading ended (cancelled, failed or the reader went away): copyNextSampleBuffer returns NULL from now on.
- (void)_stopReading;
@end

#endif
