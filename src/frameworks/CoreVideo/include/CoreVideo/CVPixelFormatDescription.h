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

#ifndef _COREVIDEO_CVPIXELFORMATDESCRIPTION_H_
#define _COREVIDEO_CVPIXELFORMATDESCRIPTION_H_

#include <CoreFoundation/CoreFoundation.h>
#include <CoreVideo/CVBase.h>

__BEGIN_DECLS

// Keys of a pixel format description dictionary
CV_EXPORT const CFStringRef kCVPixelFormatConstant; // CFNumber, the OSType of the format
CV_EXPORT const CFStringRef kCVPixelFormatComponentRange; // one of the ranges below
CV_EXPORT const CFStringRef kCVPixelFormatContainsRGB; // CFBoolean
CV_EXPORT const CFStringRef kCVPixelFormatContainsYCbCr; // CFBoolean
CV_EXPORT const CFStringRef kCVPixelFormatContainsAlpha; // CFBoolean
CV_EXPORT const CFStringRef kCVPixelFormatContainsGrayscale; // CFBoolean
CV_EXPORT const CFStringRef kCVPixelFormatBitsPerComponent; // CFNumber
CV_EXPORT const CFStringRef kCVPixelFormatBlockWidth; // CFNumber, pixels per block when more than one
CV_EXPORT const CFStringRef kCVPixelFormatPlanes; // CFArray of plane dictionaries, for planar formats
CV_EXPORT const CFStringRef kCVPixelFormatBitsPerBlock; // CFNumber
CV_EXPORT const CFStringRef kCVPixelFormatHorizontalSubsampling; // CFNumber, when greater than 1
CV_EXPORT const CFStringRef kCVPixelFormatVerticalSubsampling; // CFNumber, when greater than 1

CV_EXPORT const CFStringRef kCVPixelFormatComponentRange_VideoRange;
CV_EXPORT const CFStringRef kCVPixelFormatComponentRange_FullRange;
CV_EXPORT const CFStringRef kCVPixelFormatComponentRange_WideRange;

// The description of a pixel format, or NULL if the format is not known.
CV_EXPORT CFDictionaryRef CVPixelFormatDescriptionCreateWithPixelFormatType(CFAllocatorRef allocator, OSType pixelFormat);

__END_DECLS

#endif // _COREVIDEO_CVPIXELFORMATDESCRIPTION_H_
