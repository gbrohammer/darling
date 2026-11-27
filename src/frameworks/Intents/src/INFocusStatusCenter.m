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

#import <Intents/INFocusStatusCenter.h>

@implementation INFocusStatus
{
	NSNumber *_isFocused;
}

@synthesize isFocused = _isFocused;

+ (BOOL)supportsSecureCoding
{
	return YES;
}

- (instancetype)initWithIsFocused:(NSNumber *)isFocused
{
	self = [super init];
	if (self != nil)
		_isFocused = [isFocused copy];
	return self;
}

- (void)dealloc
{
	[_isFocused release];
	[super dealloc];
}

- (id)copyWithZone:(NSZone *)zone
{
	return [self retain];
}

- (void)encodeWithCoder:(NSCoder *)coder
{
	[coder encodeObject:_isFocused forKey:@"isFocused"];
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
	return [self initWithIsFocused:[coder decodeObjectOfClass:[NSNumber class] forKey:@"isFocused"]];
}

@end

// Darling has no Focus modes, so the user is never focused (isFocused is @NO, as macOS
// 27.2.1 reports without a Focus on). There is no consent database either: the status is
// not determined until the app asks, and asking authorizes.
@implementation INFocusStatusCenter
{
	INFocusStatusAuthorizationStatus _authorizationStatus;
}

+ (INFocusStatusCenter *)defaultCenter
{
	static INFocusStatusCenter *center;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		center = [[self alloc] init];
	});
	return center;
}

- (INFocusStatus *)focusStatus
{
	return [[[INFocusStatus alloc] initWithIsFocused:@NO] autorelease];
}

- (INFocusStatusAuthorizationStatus)authorizationStatus
{
	@synchronized (self) {
		return _authorizationStatus;
	}
}

- (void)requestAuthorizationWithCompletionHandler:(void (^)(INFocusStatusAuthorizationStatus))completionHandler
{
	@synchronized (self) {
		_authorizationStatus = INFocusStatusAuthorizationStatusAuthorized;
	}
	if (completionHandler == nil)
		return;
	void (^copied)(INFocusStatusAuthorizationStatus) = [completionHandler copy];
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
		copied(INFocusStatusAuthorizationStatusAuthorized);
		[copied release];
	});
}

@end
