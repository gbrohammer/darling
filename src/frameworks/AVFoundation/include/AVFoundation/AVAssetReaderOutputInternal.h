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

#import <Foundation/Foundation.h>

@class AVAssetReader;

// Private state of the public class of the same name without "Internal".
@interface AVAssetReaderOutputInternal : NSObject {
@public
    // The reader the output was added to; it keeps the output.
    __unsafe_unretained AVAssetReader *reader;
    BOOL alwaysCopiesSampleData;
    BOOL supportsRandomAccess;
    // Read to its end (the reader is complete when all its outputs are).
    BOOL finished;
}

@end
