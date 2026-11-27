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

#import <CoreSpotlight/CSSearchableIndex.h>

// As observed on macOS 27.2.1.
NSErrorDomain const CSIndexErrorDomain = @"CSIndexErrorDomain";

// Darling has no on-device search index (Spotlight), so indexing is not available: every
// request completes with CSIndexErrorCodeIndexingUnsupported, as on a system where
// isIndexingAvailable is NO. The completion handler runs on another queue.
static void completeUnsupported(void (^handler)(NSError *))
{
	if (handler == nil)
		return;
	void (^copied)(NSError *) = [handler copy];
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
		copied([NSError errorWithDomain:CSIndexErrorDomain code:CSIndexErrorCodeIndexingUnsupported
			userInfo:@{ NSLocalizedDescriptionKey: @"Indexing is not available in Darling" }]);
		[copied release];
	});
}

@implementation CSSearchableIndex

+ (BOOL)isIndexingAvailable
{
	return NO;
}

+ (instancetype)defaultSearchableIndex
{
	static CSSearchableIndex *index;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		index = [[self alloc] init];
	});
	return index;
}

- (instancetype)initWithName:(NSString *)name
{
	return [self initWithName:name protectionClass:nil];
}

- (instancetype)initWithName:(NSString *)name protectionClass:(NSFileProtectionType)protectionClass
{
	return [super init];
}

- (void)indexSearchableItems:(NSArray *)items completionHandler:(void (^)(NSError *))completionHandler
{
	completeUnsupported(completionHandler);
}

- (void)deleteSearchableItemsWithIdentifiers:(NSArray *)identifiers completionHandler:(void (^)(NSError *))completionHandler
{
	completeUnsupported(completionHandler);
}

- (void)deleteSearchableItemsWithDomainIdentifiers:(NSArray *)domainIdentifiers completionHandler:(void (^)(NSError *))completionHandler
{
	completeUnsupported(completionHandler);
}

- (void)deleteAllSearchableItemsWithCompletionHandler:(void (^)(NSError *))completionHandler
{
	completeUnsupported(completionHandler);
}

@end
