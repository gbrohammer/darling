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

#import <CoreSpotlight/CSSearchableItem.h>
#import <CoreSpotlight/CSSearchableItemAttributeSet.h>

// As observed on macOS 27.2.1.
NSString *const CSSearchableItemActionType = @"com.apple.corespotlightitem";
NSString *const CSSearchableItemActivityIdentifier = @"kCSSearchableItemActivityIdentifier";

// The default expiration: 30 days from now, at the next midnight (UTC), as observed on
// macOS 27.2.1.
static NSDate *defaultExpirationDate(void)
{
	NSTimeInterval day = 24 * 60 * 60;
	NSTimeInterval in30Days = [[NSDate date] timeIntervalSince1970] + 30 * day;
	return [NSDate dateWithTimeIntervalSince1970:ceil(in30Days / day) * day];
}

@implementation CSSearchableItem
{
	NSDate *_expirationDate;
}

@synthesize uniqueIdentifier = _uniqueIdentifier, domainIdentifier = _domainIdentifier;
@synthesize attributeSet = _attributeSet;

+ (BOOL)supportsSecureCoding
{
	return YES;
}

// Without a unique identifier the item gets a new UUID, as on macOS.
- (instancetype)initWithUniqueIdentifier:(NSString *)uniqueIdentifier domainIdentifier:(NSString *)domainIdentifier
	attributeSet:(CSSearchableItemAttributeSet *)attributeSet
{
	self = [super init];
	if (self != nil) {
		_uniqueIdentifier = [uniqueIdentifier copy] ?: [[[NSUUID UUID] UUIDString] retain];
		_domainIdentifier = [domainIdentifier copy];
		_attributeSet = [attributeSet retain];
		_expirationDate = [defaultExpirationDate() retain];
	}
	return self;
}

- (void)dealloc
{
	[_uniqueIdentifier release];
	[_domainIdentifier release];
	[_attributeSet release];
	[_expirationDate release];
	[super dealloc];
}

- (NSDate *)expirationDate
{
	return _expirationDate;
}

// Setting nil restores the default.
- (void)setExpirationDate:(NSDate *)expirationDate
{
	NSDate *date = [expirationDate copy] ?: [defaultExpirationDate() retain];
	[_expirationDate release];
	_expirationDate = date;
}

- (id)copyWithZone:(NSZone *)zone
{
	CSSearchableItem *copy = [[[self class] allocWithZone:zone] initWithUniqueIdentifier:_uniqueIdentifier
		domainIdentifier:_domainIdentifier attributeSet:[[_attributeSet copy] autorelease]];
	[copy setExpirationDate:_expirationDate];
	return copy;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
	[coder encodeObject:_uniqueIdentifier forKey:@"uniqueIdentifier"];
	[coder encodeObject:_domainIdentifier forKey:@"domainIdentifier"];
	[coder encodeObject:_expirationDate forKey:@"expirationDate"];
	[coder encodeObject:_attributeSet forKey:@"attributeSet"];
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
	self = [self initWithUniqueIdentifier:[coder decodeObjectOfClass:[NSString class] forKey:@"uniqueIdentifier"]
		domainIdentifier:[coder decodeObjectOfClass:[NSString class] forKey:@"domainIdentifier"]
		attributeSet:[coder decodeObjectOfClass:[CSSearchableItemAttributeSet class] forKey:@"attributeSet"]];
	if (self != nil)
		[self setExpirationDate:[coder decodeObjectOfClass:[NSDate class] forKey:@"expirationDate"]];
	return self;
}

@end

// The attributes are plain values the app sets and reads back; they go nowhere else.
@implementation CSSearchableItemAttributeSet

@synthesize contentType = _contentType, identifier = _identifier, title = _title, displayName = _displayName;
@synthesize contentDescription = _contentDescription, keywords = _keywords, thumbnailData = _thumbnailData;
@synthesize thumbnailURL = _thumbnailURL, contentURL = _contentURL;
@synthesize relatedUniqueIdentifier = _relatedUniqueIdentifier, alternateNames = _alternateNames;

static NSArray<NSString *> *attributeKeys(void)
{
	return @[ @"contentType", @"identifier", @"title", @"displayName", @"contentDescription", @"keywords",
		@"thumbnailData", @"thumbnailURL", @"contentURL", @"relatedUniqueIdentifier", @"alternateNames" ];
}

+ (BOOL)supportsSecureCoding
{
	return YES;
}

- (instancetype)initWithItemContentType:(NSString *)itemContentType
{
	self = [super init];
	if (self != nil)
		_contentType = [itemContentType copy];
	return self;
}

// A UTType gives its identifier.
- (instancetype)initWithContentType:(id)contentType
{
	return [self initWithItemContentType:[contentType respondsToSelector:@selector(identifier)] ? [contentType identifier] : nil];
}

- (void)dealloc
{
	for (NSString *key in attributeKeys())
		[self setValue:nil forKey:key];
	[super dealloc];
}

- (id)copyWithZone:(NSZone *)zone
{
	CSSearchableItemAttributeSet *copy = [[[self class] allocWithZone:zone] init];
	for (NSString *key in attributeKeys())
		[copy setValue:[self valueForKey:key] forKey:key];
	return copy;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
	for (NSString *key in attributeKeys())
		[coder encodeObject:[self valueForKey:key] forKey:key];
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
	self = [super init];
	if (self != nil) {
		NSSet *classes = [NSSet setWithObjects:[NSString class], [NSArray class], [NSData class], [NSURL class], nil];
		for (NSString *key in attributeKeys())
			[self setValue:[coder decodeObjectOfClasses:classes forKey:key] forKey:key];
	}
	return self;
}

@end
