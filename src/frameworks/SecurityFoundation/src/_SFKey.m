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

#import <SecurityFoundation/_SFKey.h>
#import <darling-stub-forwarding.h>

// A key: its raw bytes and what kind of key it is (the subclasses set them).
@implementation _SFKey {
    NSData *_keyData;
    SFKeySpecifier *_keySpecifier;
}

// For the subclasses: a key with these bytes, of this kind.
- (instancetype)_initWithKeyData:(NSData *)keyData specifier:(SFKeySpecifier *)specifier {
    if ((self = [super init]) != nil) {
        _keyData = [keyData copy];
        _keySpecifier = [specifier retain];
    }
    return self;
}

- (NSData *)keyData {
    return _keyData;
}

- (SFKeySpecifier *)keySpecifier {
    return _keySpecifier;
}

- (void)dealloc {
    [_keyData release];
    [_keySpecifier release];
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
