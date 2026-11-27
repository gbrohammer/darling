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

@class CSSearchableItem;

NS_ASSUME_NONNULL_BEGIN

extern NSErrorDomain const CSIndexErrorDomain;

typedef NS_ERROR_ENUM(CSIndexErrorDomain, CSIndexErrorCode) {
	CSIndexErrorCodeUnknownError = -1,
	CSIndexErrorCodeIndexUnavailableError = -1000,
	CSIndexErrorCodeInvalidItemError = -1001,
	CSIndexErrorCodeInvalidClientStateError = -1002,
	CSIndexErrorCodeRemoteConnectionError = -1003,
	CSIndexErrorCodeQuotaExceeded = -1004,
	CSIndexErrorCodeIndexingUnsupported = -1005,
};

// The on-device index apps add their items to.
@interface CSSearchableIndex : NSObject

+ (BOOL)isIndexingAvailable;
+ (instancetype)defaultSearchableIndex;
- (instancetype)initWithName:(NSString *)name;
- (instancetype)initWithName:(NSString *)name protectionClass:(nullable NSFileProtectionType)protectionClass;

- (void)indexSearchableItems:(NSArray<CSSearchableItem *> *)items completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
- (void)deleteSearchableItemsWithIdentifiers:(NSArray<NSString *> *)identifiers completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
- (void)deleteSearchableItemsWithDomainIdentifiers:(NSArray<NSString *> *)domainIdentifiers completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
- (void)deleteAllSearchableItemsWithCompletionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;

@end

NS_ASSUME_NONNULL_END
