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

#import <SecurityFoundation/_SFAuthenticatedCiphertext.h>
#import <darling-stub-forwarding.h>

// A ciphertext with the authentication code (the GCM tag) that proves it unchanged.
@implementation _SFAuthenticatedCiphertext {
    NSData *_authenticationCode;
}

+ (BOOL)supportsSecureCoding {
    return YES;
}

- (instancetype)initWithCiphertext:(NSData *)ciphertext authenticationCode:(NSData *)authenticationCode initializationVector:(NSData *)initializationVector {
    if ((self = [super initWithCiphertext:ciphertext initializationVector:initializationVector]) != nil)
        _authenticationCode = [authenticationCode copy];
    return self;
}

- (NSData *)authenticationCode {
    return _authenticationCode;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder]) != nil)
        _authenticationCode = [[coder decodeObjectOfClass:[NSData class] forKey:@"SFAuthenticationCode"] copy];
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    [coder encodeObject:_authenticationCode forKey:@"SFAuthenticationCode"];
}

- (BOOL)isEqual:(id)other {
    return [super isEqual:other] && [other isKindOfClass:[_SFAuthenticatedCiphertext class]]
        && [_authenticationCode isEqualToData:[(_SFAuthenticatedCiphertext *) other authenticationCode]];
}

- (void)dealloc {
    [_authenticationCode release];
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
