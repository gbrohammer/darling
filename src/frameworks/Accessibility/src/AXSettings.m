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

#import <Accessibility/AXSettings.h>

// Darling has no accessibility settings for the user to change, so these report
// the settings' defaults on macOS: animated images play, and the insertion point
// blinks. Since the settings never change, the notifications are never posted.
//
// The notification names' string values are not documented; each is its
// constant's name, the convention of Apple's notification names. To be confirmed
// by logging the constants on a Mac before this goes upstream.

NSNotificationName const AXAnimatedImagesEnabledDidChangeNotification = @"AXAnimatedImagesEnabledDidChangeNotification";
NSNotificationName const AXPrefersNonBlinkingTextInsertionIndicatorDidChangeNotification = @"AXPrefersNonBlinkingTextInsertionIndicatorDidChangeNotification";

BOOL AXAnimatedImagesEnabled(void)
{
	return YES;
}

BOOL AXPrefersNonBlinkingTextInsertionIndicator(void)
{
	return NO;
}
