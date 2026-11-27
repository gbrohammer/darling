// CFLAGS:
// Copyright (C) 2026 Darling Developers
//
// AES-128-CBC with PKCS #7 padding through CommonCrypto (CCCrypt, which uses corecrypto's ccpad_pkcs7_*):
// the ciphertexts of an empty, a short, a one-block and a longer message match OpenSSL's
// (openssl enc -aes-128-cbc -K 000102...0e0f -iv f0e0...1000), decrypting gives the messages back, and a
// ciphertext whose padding is wrong does not decrypt to the message. The same through ECB.
// Prints PASS/FAIL lines, then ALL PASSED or FAILED n.
#include <CommonCrypto/CommonCryptor.h>
#include <stdio.h>
#include <string.h>

static int failures;
#define CHECK(cond, ...) do { if (cond) printf("PASS: "); else { printf("FAIL: "); failures++; } printf(__VA_ARGS__); printf("\n"); } while (0)

static void hex(const uint8_t *data, size_t length, char *out) {
	for (size_t i = 0; i < length; i++)
		sprintf(out + 2 * i, "%02x", data[i]);
	out[2 * length] = 0;
}

int main(void) {
	static const uint8_t key[16] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15};
	static const uint8_t iv[16] = {0xf0, 0xe0, 0xd0, 0xc0, 0xb0, 0xa0, 0x90, 0x80, 0x70, 0x60, 0x50, 0x40, 0x30, 0x20, 0x10, 0x00};
	static const struct { const char *message, *cipher; } cases[] = {
		{"", "6431995611c0a30f53df1710cfc3eb76"},
		{"hello world", "f56dac4fbed51f0232e9f7905e412061"},
		{"0123456789abcdef", "88c75281d5a69df422751c7f6bd7d57add55166408a1cd14ddb57b69e6e26253"},
		{"0123456789abcdef01234", "88c75281d5a69df422751c7f6bd7d57a45772ffbbba15cd3c5e064becad6f985"},
	};
	for (size_t c = 0; c < sizeof(cases) / sizeof(cases[0]); c++) {
		uint8_t out[64], back[64];
		char text[200];
		size_t length = strlen(cases[c].message), moved = 0, backMoved = 0;
		CCCryptorStatus status = CCCrypt(kCCEncrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding, key, 16, iv,
		                                 cases[c].message, length, out, sizeof(out), &moved);
		hex(out, moved, text);
		CHECK(status == kCCSuccess && strcmp(text, cases[c].cipher) == 0, "encrypt %zu bytes: %s", length, text);
		status = CCCrypt(kCCDecrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding, key, 16, iv, out, moved, back,
		                 sizeof(back), &backMoved);
		CHECK(status == kCCSuccess && backMoved == length && memcmp(back, cases[c].message, length) == 0,
		      "decrypt back to the %zu-byte message (%zu)", length, backMoved);
	}

	// A wrong last byte of the ciphertext spoils the padding: the message does not come back.
	uint8_t out[32], back[32];
	size_t moved = 0, backMoved = 0;
	CCCrypt(kCCEncrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding, key, 16, iv, "hello world", 11, out, sizeof(out), &moved);
	out[moved - 1] ^= 0x55;
	CCCryptorStatus status = CCCrypt(kCCDecrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding, key, 16, iv, out, moved, back,
	                                 sizeof(back), &backMoved);
	CHECK(status != kCCSuccess || backMoved != 11 || memcmp(back, "hello world", 11) != 0,
	      "a corrupted ciphertext does not decrypt to the message (status %d, %zu bytes)", status, backMoved);
	// As on macOS 27: the bad padding is not reported, and the block is kept whole.
	CHECK(status == kCCSuccess && backMoved == 16, "bad padding: success, all 16 bytes (status %d, %zu bytes)", status, backMoved);

	// ECB with PKCS #7: 11 bytes in one padded block, and back.
	CCCryptorStatus e = CCCrypt(kCCEncrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding | kCCOptionECBMode, key, 16, NULL,
	                            "hello world", 11, out, sizeof(out), &moved);
	CCCryptorStatus d = CCCrypt(kCCDecrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding | kCCOptionECBMode, key, 16, NULL,
	                            out, moved, back, sizeof(back), &backMoved);
	CHECK(e == kCCSuccess && moved == 16 && d == kCCSuccess && backMoved == 11 && memcmp(back, "hello world", 11) == 0,
	      "ECB: 11 bytes encrypt to one block and back (%zu, %zu)", moved, backMoved);

	if (failures)
		printf("FAILED %d\n", failures);
	else
		printf("ALL PASSED\n");
	return failures != 0;
}
