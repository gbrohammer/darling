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

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// The attributes of an indexed item.
@interface CSSearchableItemAttributeSet : NSObject <NSCopying, NSSecureCoding>

- (instancetype)initWithItemContentType:(NSString *)itemContentType;
- (instancetype)initWithContentType:(id)contentType; // UTType

@property (nullable, copy) NSString *contentType;
@property (nullable, copy) NSString *identifier;
@property (nullable, copy) NSString *title;
@property (nullable, copy) NSString *displayName;
@property (nullable, copy) NSString *contentDescription;
@property (nullable, copy) NSArray<NSString *> *keywords;
@property (nullable, copy) NSData *thumbnailData;
@property (nullable, strong) NSURL *thumbnailURL;
@property (nullable, strong) NSURL *contentURL;
@property (nullable, copy) NSString *relatedUniqueIdentifier;
@property (nullable, copy) NSArray<NSString *> *alternateNames;

@end

NS_ASSUME_NONNULL_END
