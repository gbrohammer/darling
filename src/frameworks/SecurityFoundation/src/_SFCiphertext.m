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

#import <SecurityFoundation/_SFCiphertext.h>
#import <darling-stub-forwarding.h>

// Encrypted bytes and the initialization vector they were encrypted with.
@implementation _SFCiphertext {
@package
    NSData *_ciphertext;
    NSData *_initializationVector;
}

+ (BOOL)supportsSecureCoding {
    return YES;
}

- (instancetype)initWithCiphertext:(NSData *)ciphertext initializationVector:(NSData *)initializationVector {
    if ((self = [super init]) != nil) {
        _ciphertext = [ciphertext copy];
        _initializationVector = [initializationVector copy];
    }
    return self;
}

- (NSData *)ciphertext {
    return _ciphertext;
}

- (NSData *)initializationVector {
    return _initializationVector;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    return [self initWithCiphertext:[coder decodeObjectOfClass:[NSData class] forKey:@"SFCiphertext"]
                initializationVector:[coder decodeObjectOfClass:[NSData class] forKey:@"SFInitializationVector"]];
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_ciphertext forKey:@"SFCiphertext"];
    [coder encodeObject:_initializationVector forKey:@"SFInitializationVector"];
}

- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}

- (BOOL)isEqual:(id)other {
    if (![other isKindOfClass:[_SFCiphertext class]])
        return NO;
    _SFCiphertext *o = other;
    return [_ciphertext isEqualToData:o->_ciphertext] && [_initializationVector isEqualToData:o->_initializationVector];
}

- (NSUInteger)hash {
    return _ciphertext.hash;
}

- (void)dealloc {
    [_ciphertext release];
    [_initializationVector release];
    [super dealloc];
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
