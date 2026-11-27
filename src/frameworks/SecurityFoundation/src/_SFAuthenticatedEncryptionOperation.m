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

#import <SecurityFoundation/_SFAuthenticatedEncryptionOperation.h>
#import <CommonCrypto/CommonCryptor.h>
#import <CommonCrypto/CommonCryptorSPI.h>
#import <CommonCrypto/CommonRandom.h>
#import <darling-stub-forwarding.h>

#define GCM_IV_LENGTH 12
#define GCM_TAG_LENGTH 16

static NSError *operationError(NSInteger code, NSString *description) {
    return [NSError errorWithDomain:@"SFCryptoServicesErrorDomain" code:code userInfo:@{ NSLocalizedDescriptionKey: description }];
}

// Authenticated encryption with AES-GCM: a random 96-bit initialization vector for each
// encryption and a 128-bit authentication code, optionally over additional data.
@implementation _SFAuthenticatedEncryptionOperation {
    SFAESKeySpecifier *_keySpecifier;
}

- (instancetype)initWithKeySpecifier:(SFAESKeySpecifier *)keySpecifier {
    if ((self = [super init]) != nil)
        _keySpecifier = [keySpecifier retain];
    return self;
}

- (instancetype)init {
    return [self initWithKeySpecifier:nil];
}

- (void)dealloc {
    [_keySpecifier release];
    [super dealloc];
}

- (SFAuthenticatedCiphertext *)encrypt:(NSData *)data withKey:(SFAESKey *)key error:(NSError **)error {
    return [self encrypt:data withKey:key additionalAuthenticatedData:nil error:error];
}

- (SFAuthenticatedCiphertext *)encrypt:(NSData *)data withKey:(SFAESKey *)key additionalAuthenticatedData:(NSData *)aad error:(NSError **)error {
    NSData *keyData = key.keyData;
    if (data == nil || keyData == nil) {
        if (error)
            *error = operationError(3, @"nothing to encrypt, or no key");
        return nil;
    }
    uint8_t iv[GCM_IV_LENGTH], tag[GCM_TAG_LENGTH];
    NSMutableData *ciphertext = [NSMutableData dataWithLength:data.length];
    if (CCRandomGenerateBytes(iv, sizeof(iv)) != kCCSuccess
        || CCCryptorGCMOneshotEncrypt(kCCAlgorithmAES, keyData.bytes, keyData.length, iv, sizeof(iv),
                                      aad.bytes, aad.length, data.bytes, data.length,
                                      ciphertext.mutableBytes, tag, sizeof(tag)) != kCCSuccess) {
        if (error)
            *error = operationError(4, @"AES-GCM encryption failed");
        return nil;
    }
    return [[[SFAuthenticatedCiphertext alloc] initWithCiphertext:ciphertext
                                                authenticationCode:[NSData dataWithBytes:tag length:sizeof(tag)]
                                              initializationVector:[NSData dataWithBytes:iv length:sizeof(iv)]] autorelease];
}

- (NSData *)decrypt:(SFAuthenticatedCiphertext *)ciphertext withKey:(SFAESKey *)key error:(NSError **)error {
    return [self decrypt:ciphertext withKey:key additionalAuthenticatedData:nil error:error];
}

- (NSData *)decrypt:(SFAuthenticatedCiphertext *)ciphertext withKey:(SFAESKey *)key additionalAuthenticatedData:(NSData *)aad error:(NSError **)error {
    NSData *keyData = key.keyData;
    if (![ciphertext isKindOfClass:[SFAuthenticatedCiphertext class]] || keyData == nil
        || ciphertext.authenticationCode.length != GCM_TAG_LENGTH || ciphertext.initializationVector.length == 0) {
        if (error)
            *error = operationError(5, @"not an authenticated ciphertext, or no key");
        return nil;
    }
    NSData *input = ciphertext.ciphertext;
    NSMutableData *plaintext = [NSMutableData dataWithLength:input.length];
    // Fails when the key is wrong or the ciphertext or additional data were changed.
    if (CCCryptorGCMOneshotDecrypt(kCCAlgorithmAES, keyData.bytes, keyData.length,
                                   ciphertext.initializationVector.bytes, ciphertext.initializationVector.length,
                                   aad.bytes, aad.length, input.bytes, input.length, plaintext.mutableBytes,
                                   ciphertext.authenticationCode.bytes, GCM_TAG_LENGTH) != kCCSuccess) {
        if (error)
            *error = operationError(6, @"AES-GCM decryption failed: wrong key, or the data was changed");
        return nil;
    }
    return plaintext;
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
