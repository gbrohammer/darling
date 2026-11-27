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

#import <SecurityFoundation/_SFAESKeySpecifier.h>
#import <darling-stub-forwarding.h>

// The size of an AES key. SFAESKeyBitSize has the one value 256 (Security's keychain
// uses it); its key is 32 bytes.
@implementation _SFAESKeySpecifier {
    SFAESKeyBitSize _bitSize;
}

- (instancetype)initWithBitSize:(SFAESKeyBitSize)bitSize {
    if ((self = [super init]) != nil)
        _bitSize = bitSize;
    return self;
}

- (instancetype)init {
    return [self initWithBitSize:SFAESKeyBitSize256];
}

- (SFAESKeyBitSize)bitSize {
    return _bitSize;
}

- (NSUInteger)_keyLength {
    return 32;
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
