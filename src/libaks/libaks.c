#include <uuid/uuid.h>
#include "aks_secret_service.h"
#include <CommonCrypto/CommonSymmetricKeywrap.h>
#include <os/log.h>
#include <string.h>
#include <CommonCrypto/CommonRandom.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdbool.h>
#include <sys/stat.h>
#include <unistd.h>

#include "libaks.h"
#include "libaks_smartcard.h"

const CFStringRef kAKSKeyAcl                     = CFSTR("AKSKeyAcl");
const CFStringRef kAKSKeyAclParamRequirePasscode = CFSTR("AKSKeyAclParamRequirePasscode");
const CFStringRef kAKSKeyOpDefaultAcl            = CFSTR("AKSKeyOpDefaultAcl");
const CFStringRef kAKSKeyOpSign                  = CFSTR("AKSKeyOpSign");
const CFStringRef kAKSKeyOpComputeKey            = CFSTR("AKSKeyOpComputeKey");
const CFStringRef kAKSKeyOpAttest                = CFSTR("AKSKeyOpAttest");
const CFStringRef kAKSKeyOpDecrypt               = CFSTR("AKSKeyOpDecrypt");
const CFStringRef kAKSKeyOpEncrypt               = CFSTR("AKSKeyOpEncrypt");
const CFStringRef kAKSKeyOpDelete                = CFSTR("AKSKeyOpDelete");
const CFStringRef kAKSKeyOpECIESTranscode        = CFSTR("AKSKeyOpECIESTranscode");

void aks_smartcard_unregister(int a)
{
    printf("STUB %s\n", __PRETTY_FUNCTION__);
}

int aks_smartcard_request_unlock(int a, unsigned char *b, int c, void **d, size_t *e)
{
    printf("STUB %s\n", __PRETTY_FUNCTION__);
	return 0;
}

int aks_smartcard_unlock(int a, unsigned char *b, int c, unsigned char *d, int e, void **f, size_t *g)
{
    printf("STUB %s\n", __PRETTY_FUNCTION__);
	return 0;
}

int aks_smartcard_register(int a, unsigned char *b, int c, int d, unsigned char *e, int f, void **g, size_t *h)
{
    printf("STUB %s\n", __PRETTY_FUNCTION__);
	return 0;
}

int aks_smartcard_get_sc_usk(void *a, int b, const void **c, size_t *d)
{
    printf("STUB %s\n", __PRETTY_FUNCTION__);
	return 0;
}

int aks_smartcard_get_ec_pub(void *a, int b, const void **c, size_t *d)
{
    printf("STUB %s\n", __PRETTY_FUNCTION__);
	return 0;
}

kern_return_t aks_assert_hold(keybag_handle_t keybagHandle, AKSAssertionType_t lockAssertType, uint64_t timeout)
{
    printf("STUB %s\n", __PRETTY_FUNCTION__);
	return KERN_FAILURE;
}

kern_return_t aks_assert_drop(keybag_handle_t keybagHandle, AKSAssertionType_t lockAssertType)
{
	printf("STUB %s\n", __PRETTY_FUNCTION__);
	return KERN_FAILURE;
}

kern_return_t aks_create_bag(uint8_t* secret, int secret_size, int bag_type, keybag_handle_t* handle) {
    printf("STUB %s\n", __PRETTY_FUNCTION__);
	return KERN_FAILURE;
};

kern_return_t aks_save_bag(keybag_handle_t handle, void** bytes, int* size) {
    printf("STUB %s\n", __PRETTY_FUNCTION__);
	return KERN_FAILURE;
};

kern_return_t aks_unload_bag(keybag_handle_t handle) {
    printf("STUB %s\n", __PRETTY_FUNCTION__);
	return KERN_FAILURE;
};

kern_return_t aks_unlock_bag(keybag_handle_t handle, const void* passcode, int length) {
    printf("STUB %s\n", __PRETTY_FUNCTION__);
	return KERN_FAILURE;
};

kern_return_t aks_load_bag(const void* data, int length, keybag_handle_t* handle) {
    printf("STUB %s\n", __PRETTY_FUNCTION__);
	return KERN_FAILURE;
};

const uint8_t * aks_ref_key_get_blob(aks_ref_key_t refkey, size_t *out_blob_len) {
    printf("STUB %s\n", __PRETTY_FUNCTION__);
	return NULL;
}

const uint8_t * aks_ref_key_get_external_data(aks_ref_key_t refkey, size_t *out_external_data_len) {
    printf("STUB %s\n", __PRETTY_FUNCTION__);
	return NULL;
}

kern_return_t aks_generation(keybag_handle_t handle, generation_option_t option, uint32_t* current) {
	printf("STUB %s\n", __PRETTY_FUNCTION__);
	return kAKSReturnError;
}

kern_return_t aks_get_bag_uuid(keybag_handle_t handle, uuid_t uuid) {
	printf("STUB %s\n", __PRETTY_FUNCTION__);
	return kAKSReturnError;
}

kern_return_t aks_lock_bag(keybag_handle_t handle) {
	printf("STUB %s\n", __PRETTY_FUNCTION__);
	return kAKSReturnError;
}

int aks_operation_optional_params(const uint8_t * access_groups, size_t access_groups_len, const uint8_t * external_data, size_t external_data_len, const void * acm_handle, int acm_handle_len, void ** out_der, size_t * out_der_len) {
	printf("STUB %s\n", __PRETTY_FUNCTION__);
	return kAKSReturnError;
}

int aks_ref_key_create(keybag_handle_t handle, keyclass_t key_class, aks_key_type_t type, const uint8_t *params, size_t params_len, aks_ref_key_t *ot) {
	printf("STUB %s\n", __PRETTY_FUNCTION__);
	return kAKSReturnError;
}

int aks_ref_key_create_with_blob(keybag_handle_t keybag, const uint8_t *ref_key_blob, size_t ref_key_blob_len, aks_ref_key_t* handle) {
	printf("STUB %s\n", __PRETTY_FUNCTION__);
	return kAKSReturnError;
}

int aks_ref_key_encrypt(aks_ref_key_t handle, const uint8_t *der_params, size_t der_params_len, const void *data, size_t data_len, void **out_der, size_t *out_der_len) {
	printf("STUB %s\n", __PRETTY_FUNCTION__);
	return kAKSReturnError;
}

int aks_ref_key_decrypt(aks_ref_key_t handle, const uint8_t *der_params, size_t der_params_len, const void *data, size_t data_len, void **out_der, size_t *out_der_len) {
	printf("STUB %s\n", __PRETTY_FUNCTION__);
	return kAKSReturnError;
}

int aks_ref_key_free(aks_ref_key_t* refkey) {
	printf("STUB %s\n", __PRETTY_FUNCTION__);
	return kAKSReturnError;
}

int aks_ref_key_delete(aks_ref_key_t handle, const uint8_t *der_params, size_t der_params_len) {
	printf("STUB %s\n", __PRETTY_FUNCTION__);
	return kAKSReturnError;
}

const uint8_t * aks_ref_key_get_public_key(aks_ref_key_t refkey, size_t* out_pub_key_len) {
	printf("STUB %s\n", __PRETTY_FUNCTION__);
	return NULL;
}

// A software keybag. A Mac wraps the keys of keychain items with AppleKeyStore, in the
// kernel and the Secure Enclave; Darling has neither. Item keys are wrapped here with AES
// key wrap (RFC 3394, the scheme AppleKeyStore uses) under one random 256-bit
// key-encryption key, which the Linux desktop's secret store keeps (the Secret Service:
// KWallet, GNOME Keyring, ...; see aks_secret_service.c). Without a secret store it is
// kept in a file only its owner can read (secd runs as root). Every key class and keybag
// uses the same key: Darling does not tell a locked device apart.
#define AKS_KEK_DIR "/var/db/darling-aks"
#define AKS_KEK_PATH AKS_KEK_DIR "/kek"
#define AKS_KEK_SIZE 32

static pthread_mutex_t kekLock = PTHREAD_MUTEX_INITIALIZER;
static uint8_t kek[AKS_KEK_SIZE];
_Static_assert(AKS_KEK_SIZE == AKS_SS_KEY_SIZE, "one key size");
static bool kekLoaded;

static bool readKEKFile(uint8_t *out)
{
	int fd = open(AKS_KEK_PATH, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return false;
	bool ok = read(fd, out, AKS_KEK_SIZE) == AKS_KEK_SIZE;
	close(fd);
	return ok;
}

// The fallback when there is no desktop secret store (a headless setup): the key in a
// file only its owner (secd, as root) can read. Creates it when there is none.
static bool loadOrCreateKEKFile(uint8_t *out)
{
	if (readKEKFile(out))
		return true;
	if (errno != ENOENT)
		return false;
	mkdir(AKS_KEK_DIR, 0700);
	uint8_t fresh[AKS_KEK_SIZE];
	if (CCRandomGenerateBytes(fresh, sizeof(fresh)) != kCCSuccess)
		return false;
	// Written to a temporary file and linked into place, so that a reader never sees
	// part of it and a key another process created meanwhile is kept.
	char tmp[] = AKS_KEK_DIR "/kek.XXXXXX";
	int fd = mkstemp(tmp);
	if (fd < 0)
		return false;
	fchmod(fd, 0600);
	bool ok = write(fd, fresh, sizeof(fresh)) == sizeof(fresh) && fsync(fd) == 0;
	close(fd);
	if (ok && link(tmp, AKS_KEK_PATH) != 0)
		ok = false;
	unlink(tmp);
	memset(fresh, 0, sizeof(fresh));
	return readKEKFile(out);
}

// The key-encryption key, from the desktop's secret store (Secret Service), or from the
// fallback file when there is no secret store. Returns KERN_SUCCESS, or
// kAKSReturnNoPermission when the store's key is locked (secd then reports the keychain
// as locked rather than using another key, which would make the stored items unreadable).
static kern_return_t loadKEK(void)
{
	kern_return_t result = KERN_SUCCESS;
	pthread_mutex_lock(&kekLock);
	if (kekLoaded)
		goto out;

	uint8_t fileKEK[AKS_KEK_SIZE];
	bool haveFile = readKEKFile(fileKEK);
	int status = aks_secret_service_get_key(kek, haveFile ? fileKEK : NULL);
	if (status == AKS_SS_OK) {
		kekLoaded = true;
		if (haveFile) {
			if (memcmp(kek, fileKEK, AKS_KEK_SIZE) == 0) {
				// The file's key is in the secret store now (read back and compared).
				unlink(AKS_KEK_PATH);
				os_log(OS_LOG_DEFAULT, "aks: moved the keychain key from " AKS_KEK_PATH " into the desktop's secret store");
			} else {
				os_log_error(OS_LOG_DEFAULT, "aks: the desktop's secret store and " AKS_KEK_PATH " hold different keychain keys; "
				             "using the secret store's, keeping the file (items stored with it cannot be read)");
			}
		}
	} else if (status == AKS_SS_UNAVAILABLE) {
		os_log(OS_LOG_DEFAULT, "aks: no desktop secret store (Secret Service) on the session bus; using the key file " AKS_KEK_PATH);
		if (haveFile) {
			memcpy(kek, fileKEK, AKS_KEK_SIZE);
			kekLoaded = true;
		} else {
			kekLoaded = loadOrCreateKEKFile(kek);
		}
		if (!kekLoaded)
			result = kAKSReturnError;
	} else {
		os_log_error(OS_LOG_DEFAULT, "aks: the keychain key in the desktop's secret store is %{public}s",
		             status == AKS_SS_LOCKED ? "locked" : "not readable");
		result = status == AKS_SS_LOCKED ? kAKSReturnNoPermission : kAKSReturnError;
	}
	memset(fileKEK, 0, sizeof(fileKEK));
out:
	pthread_mutex_unlock(&kekLock);
	return result;
}

kern_return_t aks_wrap_key(const uint8_t *source, uint32_t textLength, keyclass_t keyclass, keybag_handle_t keybag, uint8_t *data, int *dest_len, keyclass_t *actual_class) {
	if (source == NULL || data == NULL || dest_len == NULL || textLength < 16 || textLength % 8 != 0)
		return kAKSReturnBadArgument;
	size_t wrappedLength = CCSymmetricWrappedSize(kCCWRAPAES, textLength);
	if (*dest_len < 0 || (size_t) *dest_len < wrappedLength)
		return kAKSReturnBadArgument;
	kern_return_t keyResult = loadKEK();
	if (keyResult != KERN_SUCCESS)
		return keyResult;
	if (CCSymmetricKeyWrap(kCCWRAPAES, CCrfc3394_iv, CCrfc3394_ivLen, kek, sizeof(kek), source, textLength, data, &wrappedLength) != 0)
		return kAKSReturnError;
	*dest_len = (int) wrappedLength;
	if (actual_class != NULL)
		*actual_class = keyclass;
	return KERN_SUCCESS;
}

kern_return_t aks_unwrap_key(const uint8_t *source, uint32_t textLength, keyclass_t keyclass, keybag_handle_t keybag, uint8_t *data, int *dest_len) {
	if (source == NULL || data == NULL || dest_len == NULL || textLength < 24 || textLength % 8 != 0)
		return kAKSReturnBadArgument;
	size_t unwrappedLength = CCSymmetricUnwrappedSize(kCCWRAPAES, textLength);
	if (*dest_len < 0 || (size_t) *dest_len < unwrappedLength)
		return kAKSReturnBadArgument;
	kern_return_t keyResult = loadKEK();
	if (keyResult != KERN_SUCCESS)
		return keyResult;
	// A key wrapped under another key-encryption key (or corrupted) cannot be unwrapped,
	// ever: kAKSReturnDecodeError, which secd answers by dropping the item.
	if (CCSymmetricKeyUnwrap(kCCWRAPAES, CCrfc3394_iv, CCrfc3394_ivLen, kek, sizeof(kek), source, textLength, data, &unwrappedLength) != 0)
		return kAKSReturnDecodeError;
	*dest_len = (int) unwrappedLength;
	return KERN_SUCCESS;
}

bool hwaes_key_available(void) {
	printf("STUB %s\n", __PRETTY_FUNCTION__);
	return false;
}
