/*
 This file is part of Darling.

 Copyright (C) 2020 Lubos Dolezel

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

#import <ProtocolBuffer/PBCodable.h>
#import <darling-stub-forwarding.h>

// The base class of generated messages: they parse themselves in -readFrom: and write
// themselves in -writeTo:; this class turns that into NSData and back.
@implementation PBCodable

- (id)initWithData:(NSData *)data {
    if ((self = [self init]) == nil)
        return nil;
    PBDataReader *reader = [[PBDataReader alloc] initWithData:data];
    BOOL ok = [self readFrom:reader] && !PBReaderHasError(reader);
    [reader release];
    if (!ok) {
        [self release];
        return nil;
    }
    return self;
}

- (NSData *)data {
    PBDataWriter *writer = [[PBDataWriter alloc] init];
    [self writeTo:writer];
    NSData *data = [writer immutableData];
    [writer release];
    return data;
}

- (NSDictionary *)dictionaryRepresentation {
    return [NSDictionary dictionary];
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector
{
    return [super methodSignatureForSelector: aSelector] ?: DarlingStubMethodSignature(aSelector);
}

- (void)forwardInvocation:(NSInvocation *)anInvocation
{
    DarlingStubForwardInvocation(self, anInvocation);
}

+ (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector
{
    return [super methodSignatureForSelector: aSelector] ?: DarlingStubMethodSignature(aSelector);
}

+ (void)forwardInvocation:(NSInvocation *)anInvocation
{
    DarlingStubForwardInvocation(self, anInvocation);
}

@end
