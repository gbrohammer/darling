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

#import "AVCaptureCameraInternal.h"

// A frame duration with the precision macOS gives rates such as 29.97 (a timescale of 1000000).
static CMTime durationForRate(double rate)
{
	if (rate <= 0)
		return kCMTimeInvalid;
	if (fabs(rate - round(rate)) < 0.0001)
		return CMTimeMake(1, (int32_t) round(rate));
	return CMTimeMake((int64_t) llround(1000000.0 / rate), 1000000);
}

@implementation AVFrameRateRange {
	Float64 _minFrameRate, _maxFrameRate;
}

+ (instancetype) _rangeWithMinRate: (double) minRate maxRate: (double) maxRate {
	AVFrameRateRange *range = [[[self alloc] init] autorelease];
	range->_minFrameRate = minRate;
	range->_maxFrameRate = maxRate;
	return range;
}

- (Float64) minFrameRate {
	return _minFrameRate;
}

- (Float64) maxFrameRate {
	return _maxFrameRate;
}

- (CMTime) minFrameDuration {
	return durationForRate(_maxFrameRate);
}

- (CMTime) maxFrameDuration {
	return durationForRate(_minFrameRate);
}

- (NSString *) description {
	return [NSString stringWithFormat: @"<AVFrameRateRange: %p %.2f - %.2f>", self, _minFrameRate, _maxFrameRate];
}

@end
