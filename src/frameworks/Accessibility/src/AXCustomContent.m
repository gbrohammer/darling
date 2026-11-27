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

#import <Accessibility/AXCustomContent.h>

static NSString *const attributedLabelKey = @"attributedLabel";
static NSString *const attributedValueKey = @"attributedValue";
static NSString *const importanceKey = @"importance";

@implementation AXCustomContent
{
	NSAttributedString *_attributedLabel;
	NSAttributedString *_attributedValue;
}

@synthesize importance = _importance;

+ (BOOL)supportsSecureCoding
{
	return YES;
}

// The designated initializer; the plain-string forms are the attributed ones without attributes.
- (instancetype)initWithAttributedLabel:(NSAttributedString *)label attributedValue:(NSAttributedString *)value
{
	self = [super init];
	if (self != nil)
	{
		_attributedLabel = [label copy] ?: [[NSAttributedString alloc] init];
		_attributedValue = [value copy] ?: [[NSAttributedString alloc] init];
		_importance = AXCustomContentImportanceDefault;
	}
	return self;
}

+ (instancetype)customContentWithAttributedLabel:(NSAttributedString *)label attributedValue:(NSAttributedString *)value
{
	return [[[self alloc] initWithAttributedLabel:label attributedValue:value] autorelease];
}

+ (instancetype)customContentWithLabel:(NSString *)label value:(NSString *)value
{
	NSAttributedString *attributedLabel = [[[NSAttributedString alloc] initWithString:label ?: @""] autorelease];
	NSAttributedString *attributedValue = [[[NSAttributedString alloc] initWithString:value ?: @""] autorelease];
	return [self customContentWithAttributedLabel:attributedLabel attributedValue:attributedValue];
}

- (void)dealloc
{
	[_attributedLabel release];
	[_attributedValue release];
	[super dealloc];
}

- (NSString *)label
{
	return [_attributedLabel string];
}

- (NSString *)value
{
	return [_attributedValue string];
}

- (NSAttributedString *)attributedLabel
{
	return _attributedLabel;
}

- (NSAttributedString *)attributedValue
{
	return _attributedValue;
}

- (id)copyWithZone:(NSZone *)zone
{
	AXCustomContent *copy = [[[self class] allocWithZone:zone] initWithAttributedLabel:_attributedLabel attributedValue:_attributedValue];
	copy->_importance = _importance;
	return copy;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
	[coder encodeObject:_attributedLabel forKey:attributedLabelKey];
	[coder encodeObject:_attributedValue forKey:attributedValueKey];
	[coder encodeInteger:(NSInteger)_importance forKey:importanceKey];
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
	NSAttributedString *label = [coder decodeObjectOfClass:[NSAttributedString class] forKey:attributedLabelKey];
	NSAttributedString *value = [coder decodeObjectOfClass:[NSAttributedString class] forKey:attributedValueKey];
	self = [self initWithAttributedLabel:label attributedValue:value];
	if (self != nil)
		_importance = (AXCustomContentImportance)[coder decodeIntegerForKey:importanceKey];
	return self;
}

- (BOOL)isEqual:(id)other
{
	if (other == self)
		return YES;
	if (![other isKindOfClass:[AXCustomContent class]])
		return NO;
	AXCustomContent *content = other;
	return [_attributedLabel isEqual:content->_attributedLabel]
		&& [_attributedValue isEqual:content->_attributedValue]
		&& _importance == content->_importance;
}

- (NSUInteger)hash
{
	return [_attributedLabel hash] ^ ([_attributedValue hash] << 1) ^ _importance;
}

@end
