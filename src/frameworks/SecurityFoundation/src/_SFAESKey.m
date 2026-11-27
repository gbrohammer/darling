/*
 This file is part of Darling.

 Copyright (C) 2019 Lubos Dolezel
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

#import <SecurityFoundation/_SFAESKey.h>
#import <CommonCrypto/CommonRandom.h>
#import <darling-stub-forwarding.h>

NSString *const _SFAESKeyErrorDomain = @"SFCryptoServicesErrorDomain";

@interface _SFAESKeySpecifier (Length)
- (NSUInteger)_keyLength;
@end

@interface _SFKey (Internal)
- (instancetype)_initWithKeyData:(NSData *)keyData specifier:(SFKeySpecifier *)specifier;
@end

// An AES key of the specifier's size: random, or from given bytes of that size.
@implementation _SFAESKey

- (instancetype)initRandomKeyWithSpecifier:(SFAESKeySpecifier *)specifier error:(NSError **)error {
    NSUInteger length = specifier != nil ? [specifier _keyLength] : 32;
    NSMutableData *bytes = [NSMutableData dataWithLength:length];
    if (CCRandomGenerateBytes(bytes.mutableBytes, length) != kCCSuccess) {
        if (error)
            *error = [NSError errorWithDomain:_SFAESKeyErrorDomain code:1 userInfo:@{ NSLocalizedDescriptionKey: @"no random bytes for an AES key" }];
        [self release];
        return nil;
    }
    return [self initWithData:bytes specifier:specifier error:error];
}

- (instancetype)initWithData:(NSData *)data specifier:(SFAESKeySpecifier *)specifier error:(NSError **)error {
    NSUInteger length = specifier != nil ? [specifier _keyLength] : 32;
    if (data == nil || data.length != length) {
        if (error)
            *error = [NSError errorWithDomain:_SFAESKeyErrorDomain code:2 userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"an AES key of %lu bytes was given %lu bytes", (unsigned long) length, (unsigned long) data.length] }];
        [self release];
        return nil;
    }
    SFAESKeySpecifier *kind = specifier != nil ? [specifier retain] : [[_SFAESKeySpecifier alloc] initWithBitSize:SFAESKeyBitSize256];
    self = [self _initWithKeyData:data specifier:kind];
    [kind release];
    return self;
}

// Methods not implemented here are reported as stubs.
- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector {
    return [super methodSignatureForSelector: aSelector] ?: DarlingStubMethodSignature(aSelector);
}

- (void)forwardInvocation:(NSInvocation *)anInvocation {
    DarlingStubForwardInvocation(self, anInvocation);
}

+ (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector {
    return [super methodSignatureForSelector: aSelector] ?: DarlingStubMethodSignature(aSelector);
}

+ (void)forwardInvocation:(NSInvocation *)anInvocation {
    DarlingStubForwardInvocation(self, anInvocation);
}
@end
