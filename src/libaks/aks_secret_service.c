/*
 * This file is part of Darling.
 *
 * Copyright (C) 2026 Darling Developers
 *
 * Darling is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * Darling is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with Darling.  If not, see <http://www.gnu.org/licenses/>.
 */

// The keychain's key-encryption key in the desktop's secret store, through the
// freedesktop Secret Service API (org.freedesktop.secrets: KWallet, GNOME Keyring,
// KeePassXC, ...) on the session bus. Specification:
// https://specifications.freedesktop.org/secret-service-spec/latest/
//
// The secret travels encrypted: the session uses the specification's
// dh-ietf1024-sha256-aes128-cbc-pkcs7 algorithm (Diffie-Hellman over the 1024-bit
// MODP group of RFC 2409, HKDF-SHA256 to a 128-bit AES key, AES-CBC with PKCS#7
// padding). A locked collection or item is unlocked through the service's prompt,
// which the desktop shows to the user.

#include "aks_secret_service.h"

#include <CommonCrypto/CommonCrypto.h>
#include <CommonCrypto/CommonHMAC.h>
#include <CommonCrypto/CommonRandom.h>
#include <darling_dbus.h>
#include <os/log.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <dirent.h>
#include <dlfcn.h>
#include <sys/stat.h>
#include <unistd.h>

#define SS_NAME "org.freedesktop.secrets"
#define SS_PATH "/org/freedesktop/secrets"
#define SS_SERVICE "org.freedesktop.Secret.Service"
#define SS_PROMPT "org.freedesktop.Secret.Prompt"
#define SS_DEFAULT_COLLECTION "/org/freedesktop/secrets/aliases/default"
#define SS_ALGORITHM "dh-ietf1024-sha256-aes128-cbc-pkcs7"
#define CALL_TIMEOUT_MS 10000
// How long the user has to answer an unlock prompt.
#define PROMPT_TIMEOUT_SECONDS 300

// Darling's items are told apart by these attributes: application=darling, type=<what>.
static const char *const ATTRIBUTE_APPLICATION = "darling";
static const char *const KEK_TYPE = "keychain-kek";
static const char *const KEK_LABEL = "Darling keychain key";

// RFC 2409 section 6.2, the second Oakley group (1024-bit MODP), generator 2.
static const uint8_t DH_PRIME[128] = {
	0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xC9,0x0F,0xDA,0xA2,0x21,0x68,0xC2,0x34,
	0xC4,0xC6,0x62,0x8B,0x80,0xDC,0x1C,0xD1,0x29,0x02,0x4E,0x08,0x8A,0x67,0xCC,0x74,
	0x02,0x0B,0xBE,0xA6,0x3B,0x13,0x9B,0x22,0x51,0x4A,0x08,0x79,0x8E,0x34,0x04,0xDD,
	0xEF,0x95,0x19,0xB3,0xCD,0x3A,0x43,0x1B,0x30,0x2B,0x0A,0x6D,0xF2,0x5F,0x14,0x37,
	0x4F,0xE1,0x35,0x6D,0x6D,0x51,0xC2,0x45,0xE4,0x85,0xB5,0x76,0x62,0x5E,0x7E,0xC6,
	0xF4,0x4C,0x42,0xE9,0xA6,0x37,0xED,0x6B,0x0B,0xFF,0x5C,0xB6,0xF4,0x06,0xB7,0xED,
	0xEE,0x38,0x6B,0xFB,0x5A,0x89,0x9F,0xA5,0xAE,0x9F,0x24,0x11,0x7C,0x4B,0x1F,0xE6,
	0x49,0x28,0x66,0x51,0xEC,0xE6,0x53,0x81,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,
};

struct ss_session {
	const struct darling_dbus *api;
	DBusConnection *connection;
	char *path;       // the session object
	uint8_t key[16];  // AES key agreed with the service
	const char *type;  // the item's type attribute
	const char *label; // the label of an item this session creates
};

static void secure_zero(void *p, size_t n)
{
	volatile uint8_t *v = p;
	while (n--)
		*v++ = 0;
}

// MARK: - Bus

// A launchd daemon (secd) has no session bus variables. The user's session bus is the
// socket /run/user/<uid>/bus of the host, which Darling code sees under
// /Volumes/SystemRoot; the native libdbus connects with the host path. In a rootless
// prefix only the user's own runtime directory is accessible, so the first socket that
// can be opened is the user's.
static bool find_user_bus(char *path, size_t size)
{
	static const char guest_root[] = "/Volumes/SystemRoot";
	DIR *dir = opendir("/Volumes/SystemRoot/run/user");
	if (dir == NULL)
		return false;
	bool found = false;
	struct dirent *entry;
	while (!found && (entry = readdir(dir)) != NULL) {
		if (entry->d_name[0] < '0' || entry->d_name[0] > '9')
			continue;
		char guest_path[512];
		snprintf(guest_path, sizeof(guest_path), "%s/run/user/%s/bus", guest_root, entry->d_name);
		struct stat st;
		if (stat(guest_path, &st) == 0 && S_ISSOCK(st.st_mode) && access(guest_path, R_OK | W_OK) == 0) {
			found = snprintf(path, size, "/run/user/%s/bus", entry->d_name) < (int) size;
		}
	}
	closedir(dir);
	return found;
}

static char *session_bus_address(const struct darling_dbus *api)
{
	const char *env = getenv("DBUS_SESSION_BUS_ADDRESS");
	if (env != NULL && env[0] != '\0')
		return strdup(env);
	char path[512];
	const char *runtime = getenv("XDG_RUNTIME_DIR");
	if (runtime != NULL && runtime[0] == '/') {
		if (snprintf(path, sizeof(path), "%s/bus", runtime) >= (int) sizeof(path))
			return NULL;
	} else if (!find_user_bus(path, sizeof(path))) {
		return NULL;
	}
	char *escaped = api->address_escape_value(path);
	if (escaped == NULL)
		return NULL;
	size_t length = strlen("unix:path=") + strlen(escaped) + 1;
	char *address = malloc(length);
	if (address != NULL)
		snprintf(address, length, "unix:path=%s", escaped);
	api->free(escaped);
	return address;
}

static DBusConnection *open_session_bus(const struct darling_dbus *api)
{
	char *address = session_bus_address(api);
	if (address == NULL) {
		os_log(OS_LOG_DEFAULT, "aks: no session bus address (no DBUS_SESSION_BUS_ADDRESS, XDG_RUNTIME_DIR or /run/user/<uid>/bus)");
		return NULL;
	}
	DBusError error;
	api->error_init(&error);
	DBusConnection *connection = api->connection_open_private(address, &error);
	if (connection != NULL && !api->bus_register(connection, &error)) {
		api->connection_close(connection);
		api->connection_unref(connection);
		connection = NULL;
	}
	if (connection == NULL)
		os_log_error(OS_LOG_DEFAULT, "aks: cannot connect to the session bus at %{public}s: %{public}s: %{public}s", address,
		             error.name ? error.name : "?", error.message ? error.message : "");
	free(address);
	api->error_free(&error);
	return connection;
}

// Sends call (consumed) and returns the reply, or NULL; *unknown is set when the error
// says that nothing provides the service.
static DBusMessage *call(struct ss_session *s, DBusMessage *message, bool *unknown)
{
	DBusError error;
	s->api->error_init(&error);
	DBusMessage *reply = s->api->connection_send_with_reply_and_block(s->connection, message, CALL_TIMEOUT_MS, &error);
	if (reply == NULL) {
		if (unknown != NULL)
			*unknown = error.name != NULL && (strcmp(error.name, "org.freedesktop.DBus.Error.ServiceUnknown") == 0
			                                  || strcmp(error.name, "org.freedesktop.DBus.Error.NameHasNoOwner") == 0);
		os_log_error(OS_LOG_DEFAULT, "aks: Secret Service call failed: %{public}s: %{public}s",
		             error.name ? error.name : "?", error.message ? error.message : "");
	}
	s->api->error_free(&error);
	s->api->message_unref(message);
	return reply;
}

static bool append_bytes(const struct darling_dbus *api, DBusMessageIter *iter, const uint8_t *bytes, size_t length)
{
	DBusMessageIter array;
	if (!api->message_iter_open_container(iter, DBUS_TYPE_ARRAY, "y", &array))
		return false;
	for (size_t i = 0; i < length; i++) {
		if (!api->message_iter_append_basic(&array, DBUS_TYPE_BYTE, &bytes[i]))
			return false;
	}
	return api->message_iter_close_container(iter, &array);
}

// Reads an "ay" at iter into buffer (at most capacity bytes); returns the length or -1.
static ssize_t read_bytes(const struct darling_dbus *api, DBusMessageIter *iter, uint8_t *buffer, size_t capacity)
{
	if (api->message_iter_get_arg_type(iter) != DBUS_TYPE_ARRAY)
		return -1;
	DBusMessageIter array;
	api->message_iter_recurse(iter, &array);
	size_t length = 0;
	while (api->message_iter_get_arg_type(&array) == DBUS_TYPE_BYTE) {
		if (length == capacity)
			return -1;
		api->message_iter_get_basic(&array, &buffer[length++]);
		api->message_iter_next(&array);
	}
	return (ssize_t) length;
}

static bool append_attributes(const struct darling_dbus *api, DBusMessageIter *iter, const char *type)
{
	const char *attributes[][2] = {
		{ "application", ATTRIBUTE_APPLICATION },
		{ "type", type },
	};
	DBusMessageIter dict, entry;
	if (!api->message_iter_open_container(iter, DBUS_TYPE_ARRAY, "{ss}", &dict))
		return false;
	for (size_t i = 0; i < sizeof(attributes) / sizeof(attributes[0]); i++) {
		if (!api->message_iter_open_container(&dict, DBUS_TYPE_DICT_ENTRY, NULL, &entry)
		    || !api->message_iter_append_basic(&entry, DBUS_TYPE_STRING, &attributes[i][0])
		    || !api->message_iter_append_basic(&entry, DBUS_TYPE_STRING, &attributes[i][1])
		    || !api->message_iter_close_container(&dict, &entry))
			return false;
	}
	return api->message_iter_close_container(iter, &dict);
}

// MARK: - Big numbers (the host's GMP)

// GMP's mpz_t (gmp.h), whose layout is part of GMP's stable ABI; the functions are the
// host library's, through Darling's wrapper (src/native, wrap_elf(gmp ...)).
typedef struct { int alloc; int size; void *limbs; } mpz;
static struct {
	void (*init)(mpz *);
	void (*clear)(mpz *);
	void (*set_ui)(mpz *, unsigned long);
	void (*import)(mpz *, size_t, int, size_t, int, size_t, const void *);
	void *(*export)(void *, size_t *, int, size_t, int, size_t, const mpz *);
	void (*powm)(mpz *, const mpz *, const mpz *, const mpz *);
} gmp;

static bool load_gmp(void)
{
	static int loaded; // 0 not tried, 1 loaded, -1 failed
	if (loaded)
		return loaded > 0;
	void *lib = dlopen("/usr/lib/native/libgmp.dylib", RTLD_NOW | RTLD_LOCAL);
	if (lib != NULL) {
		gmp.init = dlsym(lib, "__gmpz_init");
		gmp.clear = dlsym(lib, "__gmpz_clear");
		gmp.set_ui = dlsym(lib, "__gmpz_set_ui");
		gmp.import = dlsym(lib, "__gmpz_import");
		gmp.export = dlsym(lib, "__gmpz_export");
		gmp.powm = dlsym(lib, "__gmpz_powm");
	}
	loaded = gmp.init && gmp.clear && gmp.set_ui && gmp.import && gmp.export && gmp.powm ? 1 : -1;
	if (loaded < 0)
		os_log_error(OS_LOG_DEFAULT, "aks: cannot load the host's GMP (/usr/lib/native/libgmp.dylib) for the Secret Service session");
	return loaded > 0;
}

// The number as 128 big-endian bytes (the size of the prime), or false if it is larger.
static bool to_bytes(const mpz *n, uint8_t out[128])
{
	size_t count = 0;
	uint8_t buffer[129];
	gmp.export(buffer, &count, 1, 1, 1, 0, n);
	if (count > 128)
		return false;
	memset(out, 0, 128);
	memcpy(out + 128 - count, buffer, count);
	return true;
}

// MARK: - Session (Diffie-Hellman key agreement)

// HKDF-SHA256 (RFC 5869) with an empty salt and info, as the specification uses it.
static void hkdf_sha256(const uint8_t *ikm, size_t ikm_length, uint8_t *out, size_t out_length)
{
	uint8_t salt[CC_SHA256_DIGEST_LENGTH] = { 0 };
	uint8_t prk[CC_SHA256_DIGEST_LENGTH];
	CCHmac(kCCHmacAlgSHA256, salt, sizeof(salt), ikm, ikm_length, prk);
	uint8_t block[CC_SHA256_DIGEST_LENGTH];
	uint8_t counter = 1;
	CCHmacContext context;
	CCHmacInit(&context, kCCHmacAlgSHA256, prk, sizeof(prk));
	CCHmacUpdate(&context, &counter, 1);
	CCHmacFinal(&context, block);
	memcpy(out, block, out_length < sizeof(block) ? out_length : sizeof(block));
	secure_zero(prk, sizeof(prk));
	secure_zero(block, sizeof(block));
}

static bool open_session(struct ss_session *s, bool *unknown)
{
	if (!load_gmp())
		return false;
	bool ok = false;
	mpz prime, generator, private_key, public_key, server_key, shared;
	gmp.init(&prime); gmp.init(&generator); gmp.init(&private_key);
	gmp.init(&public_key); gmp.init(&server_key); gmp.init(&shared);
	uint8_t secret[128], public_bytes[128], server_bytes[256], shared_bytes[128];

	gmp.import(&prime, sizeof(DH_PRIME), 1, 1, 1, 0, DH_PRIME);
	gmp.set_ui(&generator, 2);
	// A random exponent below the prime: its top bit is cleared.
	if (CCRandomGenerateBytes(secret, sizeof(secret)) != kCCSuccess)
		goto out;
	secret[0] &= 0x7f;
	gmp.import(&private_key, sizeof(secret), 1, 1, 1, 0, secret);
	gmp.powm(&public_key, &generator, &private_key, &prime);
	if (!to_bytes(&public_key, public_bytes))
		goto out;

	DBusMessage *message = s->api->message_new_method_call(SS_NAME, SS_PATH, SS_SERVICE, "OpenSession");
	if (message == NULL)
		goto out;
	DBusMessageIter args, variant;
	const char *algorithm = SS_ALGORITHM;
	s->api->message_iter_init_append(message, &args);
	if (!s->api->message_iter_append_basic(&args, DBUS_TYPE_STRING, &algorithm)
	    || !s->api->message_iter_open_container(&args, DBUS_TYPE_VARIANT, "ay", &variant)
	    || !append_bytes(s->api, &variant, public_bytes, sizeof(public_bytes))
	    || !s->api->message_iter_close_container(&args, &variant)) {
		s->api->message_unref(message);
		goto out;
	}
	DBusMessage *reply = call(s, message, unknown);
	if (reply == NULL)
		goto out;
	// (v output, o result): output is the service's public key.
	DBusMessageIter iter, inner;
	ssize_t server_length = -1;
	const char *path = NULL;
	if (s->api->message_iter_init(reply, &iter) && s->api->message_iter_get_arg_type(&iter) == DBUS_TYPE_VARIANT) {
		s->api->message_iter_recurse(&iter, &inner);
		server_length = read_bytes(s->api, &inner, server_bytes, sizeof(server_bytes));
		s->api->message_iter_next(&iter);
		if (s->api->message_iter_get_arg_type(&iter) == DBUS_TYPE_OBJECT_PATH)
			s->api->message_iter_get_basic(&iter, &path);
	}
	if (server_length > 0 && path != NULL) {
		gmp.import(&server_key, (size_t) server_length, 1, 1, 1, 0, server_bytes);
		gmp.powm(&shared, &server_key, &private_key, &prime);
		if (to_bytes(&shared, shared_bytes)) {
			hkdf_sha256(shared_bytes, sizeof(shared_bytes), s->key, sizeof(s->key));
			s->path = strdup(path);
			ok = s->path != NULL;
		}
	}
	s->api->message_unref(reply);
out:
	secure_zero(secret, sizeof(secret));
	secure_zero(shared_bytes, sizeof(shared_bytes));
	gmp.clear(&prime); gmp.clear(&generator); gmp.clear(&private_key);
	gmp.clear(&public_key); gmp.clear(&server_key); gmp.clear(&shared);
	return ok;
}

static void close_session(struct ss_session *s)
{
	if (s->path != NULL) {
		DBusMessage *message = s->api->message_new_method_call(SS_NAME, s->path, "org.freedesktop.Secret.Session", "Close");
		if (message != NULL) {
			DBusMessage *reply = call(s, message, NULL);
			if (reply != NULL)
				s->api->message_unref(reply);
		}
		free(s->path);
		s->path = NULL;
	}
	if (s->connection != NULL) {
		s->api->connection_close(s->connection);
		s->api->connection_unref(s->connection);
		s->connection = NULL;
	}
	secure_zero(s->key, sizeof(s->key));
}

// MARK: - Prompts

// Runs the prompt at path (unless it is "/", no prompt) and waits for its Completed
// signal. Returns true when the user completed it, false when it was dismissed or
// timed out.
static bool run_prompt(struct ss_session *s, const char *path)
{
	if (path == NULL || strcmp(path, "/") == 0)
		return true;
	char rule[600];
	snprintf(rule, sizeof(rule), "type='signal',interface='" SS_PROMPT "',member='Completed',path='%s'", path);
	DBusError error;
	s->api->error_init(&error);
	s->api->bus_add_match(s->connection, rule, &error);
	s->api->error_free(&error);

	DBusMessage *message = s->api->message_new_method_call(SS_NAME, path, SS_PROMPT, "Prompt");
	if (message == NULL)
		return false;
	DBusMessageIter args;
	const char *window = "";
	s->api->message_iter_init_append(message, &args);
	s->api->message_iter_append_basic(&args, DBUS_TYPE_STRING, &window);
	DBusMessage *reply = call(s, message, NULL);
	if (reply == NULL)
		return false;
	s->api->message_unref(reply);

	os_log(OS_LOG_DEFAULT, "aks: waiting for the user to answer the desktop's unlock prompt");
	time_t deadline = time(NULL) + PROMPT_TIMEOUT_SECONDS;
	while (time(NULL) < deadline) {
		s->api->connection_read_write(s->connection, 1000);
		DBusMessage *signal;
		while ((signal = s->api->connection_pop_message(s->connection)) != NULL) {
			bool done = false, dismissed = true;
			const char *signal_path = s->api->message_get_path(signal);
			if (s->api->message_is_signal(signal, SS_PROMPT, "Completed") && signal_path != NULL && strcmp(signal_path, path) == 0) {
				DBusMessageIter iter;
				dbus_bool_t value = TRUE;
				if (s->api->message_iter_init(signal, &iter) && s->api->message_iter_get_arg_type(&iter) == DBUS_TYPE_BOOLEAN) {
					s->api->message_iter_get_basic(&iter, &value);
					dismissed = value;
				}
				done = true;
			}
			s->api->message_unref(signal);
			if (done)
				return !dismissed;
		}
	}
	os_log_error(OS_LOG_DEFAULT, "aks: the unlock prompt was not answered in time");
	return false;
}

// Unlocks one object (an item or a collection); true when it is unlocked afterwards.
static bool unlock(struct ss_session *s, const char *object)
{
	DBusMessage *message = s->api->message_new_method_call(SS_NAME, SS_PATH, SS_SERVICE, "Unlock");
	if (message == NULL)
		return false;
	DBusMessageIter args, array;
	s->api->message_iter_init_append(message, &args);
	if (!s->api->message_iter_open_container(&args, DBUS_TYPE_ARRAY, "o", &array)
	    || !s->api->message_iter_append_basic(&array, DBUS_TYPE_OBJECT_PATH, &object)
	    || !s->api->message_iter_close_container(&args, &array)) {
		s->api->message_unref(message);
		return false;
	}
	DBusMessage *reply = call(s, message, NULL);
	if (reply == NULL)
		return false;
	// (ao unlocked, o prompt)
	DBusMessageIter iter, list;
	bool unlocked = false;
	char *prompt = NULL;
	if (s->api->message_iter_init(reply, &iter)) {
		s->api->message_iter_recurse(&iter, &list);
		unlocked = s->api->message_iter_get_arg_type(&list) == DBUS_TYPE_OBJECT_PATH;
		s->api->message_iter_next(&iter);
		const char *p = NULL;
		if (s->api->message_iter_get_arg_type(&iter) == DBUS_TYPE_OBJECT_PATH)
			s->api->message_iter_get_basic(&iter, &p);
		if (p != NULL)
			prompt = strdup(p);
	}
	s->api->message_unref(reply);
	if (!unlocked && prompt != NULL)
		unlocked = run_prompt(s, prompt);
	free(prompt);
	return unlocked;
}

// MARK: - Items

// Finds the item; returns its path (to free) or NULL, with *locked telling whether it is.
static char *find_item(struct ss_session *s, bool *locked)
{
	DBusMessage *message = s->api->message_new_method_call(SS_NAME, SS_PATH, SS_SERVICE, "SearchItems");
	if (message == NULL)
		return NULL;
	DBusMessageIter args;
	s->api->message_iter_init_append(message, &args);
	if (!append_attributes(s->api, &args, s->type)) {
		s->api->message_unref(message);
		return NULL;
	}
	DBusMessage *reply = call(s, message, NULL);
	if (reply == NULL)
		return NULL;
	// (ao unlocked, ao locked)
	char *found = NULL;
	DBusMessageIter iter, list;
	if (s->api->message_iter_init(reply, &iter)) {
		for (int i = 0; i < 2 && found == NULL; i++) {
			s->api->message_iter_recurse(&iter, &list);
			if (s->api->message_iter_get_arg_type(&list) == DBUS_TYPE_OBJECT_PATH) {
				const char *p;
				s->api->message_iter_get_basic(&list, &p);
				found = strdup(p);
				*locked = i == 1;
			}
			s->api->message_iter_next(&iter);
		}
	}
	s->api->message_unref(reply);
	return found;
}

// Reads the secret of item into key (AKS_SS_KEY_SIZE bytes).
static bool get_secret(struct ss_session *s, const char *item, uint8_t *key)
{
	DBusMessage *message = s->api->message_new_method_call(SS_NAME, SS_PATH, SS_SERVICE, "GetSecrets");
	if (message == NULL)
		return false;
	DBusMessageIter args, array;
	const char *session = s->path;
	s->api->message_iter_init_append(message, &args);
	if (!s->api->message_iter_open_container(&args, DBUS_TYPE_ARRAY, "o", &array)
	    || !s->api->message_iter_append_basic(&array, DBUS_TYPE_OBJECT_PATH, &item)
	    || !s->api->message_iter_close_container(&args, &array)
	    || !s->api->message_iter_append_basic(&args, DBUS_TYPE_OBJECT_PATH, &session)) {
		s->api->message_unref(message);
		return false;
	}
	DBusMessage *reply = call(s, message, NULL);
	if (reply == NULL)
		return false;
	// a{o(oayays)}: the item's secret is (session, parameters = IV, value = ciphertext, content type).
	bool ok = false;
	uint8_t iv[16], ciphertext[64], plaintext[64];
	DBusMessageIter iter, dict, entry, secret;
	if (s->api->message_iter_init(reply, &iter) && s->api->message_iter_get_arg_type(&iter) == DBUS_TYPE_ARRAY) {
		s->api->message_iter_recurse(&iter, &dict);
		if (s->api->message_iter_get_arg_type(&dict) == DBUS_TYPE_DICT_ENTRY) {
			s->api->message_iter_recurse(&dict, &entry);
			s->api->message_iter_next(&entry); // the item path
			if (s->api->message_iter_get_arg_type(&entry) == DBUS_TYPE_STRUCT) {
				s->api->message_iter_recurse(&entry, &secret);
				s->api->message_iter_next(&secret); // the session
				ssize_t iv_length = read_bytes(s->api, &secret, iv, sizeof(iv));
				s->api->message_iter_next(&secret);
				ssize_t length = read_bytes(s->api, &secret, ciphertext, sizeof(ciphertext));
				size_t out = 0;
				CCCryptorStatus status = kCCParamError;
				if (iv_length == sizeof(iv) && length > 0 && length % 16 == 0)
					status = CCCrypt(kCCDecrypt, kCCAlgorithmAES, 0, s->key, sizeof(s->key), iv,
					                 ciphertext, (size_t) length, plaintext, sizeof(plaintext), &out);
				// PKCS#7 padding (removed here: CCCrypt's padding option is not available).
				size_t padding = out > 0 ? plaintext[out - 1] : 0;
				bool padded = status == kCCSuccess && padding >= 1 && padding <= 16 && padding <= out;
				for (size_t i = 0; padded && i < padding; i++)
					padded = plaintext[out - 1 - i] == padding;
				if (padded)
					out -= padding;
				if (padded && out == AKS_SS_KEY_SIZE) {
					memcpy(key, plaintext, AKS_SS_KEY_SIZE);
					ok = true;
				} else {
					os_log_error(OS_LOG_DEFAULT, "aks: cannot read the secret: parameters %zd bytes, value %zd bytes, decryption %d, %zu bytes",
					             iv_length, length, (int) status, out);
				}
			}
		}
	}
	secure_zero(plaintext, sizeof(plaintext));
	s->api->message_unref(reply);
	return ok;
}

// Stores key as a new item of the default collection (never replacing one).
static bool create_item(struct ss_session *s, const uint8_t *key)
{
	if (!unlock(s, SS_DEFAULT_COLLECTION))
		return false;
	// PKCS#7 padding of the 32-byte key: a whole block of 16 bytes of value 16.
	uint8_t iv[16], padded[AKS_SS_KEY_SIZE + 16], ciphertext[64];
	memcpy(padded, key, AKS_SS_KEY_SIZE);
	memset(padded + AKS_SS_KEY_SIZE, 16, 16);
	size_t length = 0;
	bool encrypted = CCRandomGenerateBytes(iv, sizeof(iv)) == kCCSuccess
		&& CCCrypt(kCCEncrypt, kCCAlgorithmAES, 0, s->key, sizeof(s->key), iv,
		           padded, sizeof(padded), ciphertext, sizeof(ciphertext), &length) == kCCSuccess;
	secure_zero(padded, sizeof(padded));
	if (!encrypted)
		return false;

	DBusMessage *message = s->api->message_new_method_call(SS_NAME, SS_DEFAULT_COLLECTION, "org.freedesktop.Secret.Collection", "CreateItem");
	if (message == NULL)
		return false;
	DBusMessageIter args, properties, entry, variant, secret;
	const char *label_key = "org.freedesktop.Secret.Item.Label";
	const char *attributes_key = "org.freedesktop.Secret.Item.Attributes";
	const char *content_type = "application/octet-stream";
	const char *session = s->path;
	dbus_bool_t replace = FALSE;
	const struct darling_dbus *api = s->api;
	api->message_iter_init_append(message, &args);
	bool built = api->message_iter_open_container(&args, DBUS_TYPE_ARRAY, "{sv}", &properties)
		&& api->message_iter_open_container(&properties, DBUS_TYPE_DICT_ENTRY, NULL, &entry)
		&& api->message_iter_append_basic(&entry, DBUS_TYPE_STRING, &label_key)
		&& api->message_iter_open_container(&entry, DBUS_TYPE_VARIANT, "s", &variant)
		&& api->message_iter_append_basic(&variant, DBUS_TYPE_STRING, &s->label)
		&& api->message_iter_close_container(&entry, &variant)
		&& api->message_iter_close_container(&properties, &entry)
		&& api->message_iter_open_container(&properties, DBUS_TYPE_DICT_ENTRY, NULL, &entry)
		&& api->message_iter_append_basic(&entry, DBUS_TYPE_STRING, &attributes_key)
		&& api->message_iter_open_container(&entry, DBUS_TYPE_VARIANT, "a{ss}", &variant)
		&& append_attributes(api, &variant, s->type)
		&& api->message_iter_close_container(&entry, &variant)
		&& api->message_iter_close_container(&properties, &entry)
		&& api->message_iter_close_container(&args, &properties)
		&& api->message_iter_open_container(&args, DBUS_TYPE_STRUCT, NULL, &secret)
		&& api->message_iter_append_basic(&secret, DBUS_TYPE_OBJECT_PATH, &session)
		&& append_bytes(api, &secret, iv, sizeof(iv))
		&& append_bytes(api, &secret, ciphertext, length)
		&& api->message_iter_append_basic(&secret, DBUS_TYPE_STRING, &content_type)
		&& api->message_iter_close_container(&args, &secret)
		&& api->message_iter_append_basic(&args, DBUS_TYPE_BOOLEAN, &replace);
	if (!built) {
		api->message_unref(message);
		return false;
	}
	DBusMessage *reply = call(s, message, NULL);
	if (reply == NULL)
		return false;
	// (o item, o prompt): a prompt when the collection needs one to add items.
	DBusMessageIter iter;
	const char *item = NULL, *prompt = NULL;
	if (api->message_iter_init(reply, &iter)) {
		api->message_iter_get_basic(&iter, &item);
		api->message_iter_next(&iter);
		if (api->message_iter_get_arg_type(&iter) == DBUS_TYPE_OBJECT_PATH)
			api->message_iter_get_basic(&iter, &prompt);
	}
	char *prompt_copy = prompt != NULL ? strdup(prompt) : NULL;
	bool created = item != NULL && strcmp(item, "/") != 0;
	api->message_unref(reply);
	if (!created && prompt_copy != NULL)
		created = run_prompt(s, prompt_copy);
	free(prompt_copy);
	return created;
}

// MARK: - Entry point

int aks_secret_service_get_key(uint8_t *key, const uint8_t *candidate)
{
	return aks_secret_service_get_secret(KEK_TYPE, KEK_LABEL, key, candidate);
}

int aks_secret_service_get_secret(const char *type, const char *label, uint8_t *key, const uint8_t *candidate)
{
	struct ss_session s = { .type = type, .label = label };
	s.api = darling_dbus_get(0);
	if (s.api == NULL) {
		os_log_error(OS_LOG_DEFAULT, "aks: cannot load Darling's libdbus wrapper (" DARLING_DBUS_WRAPPER_PATH ")");
		return AKS_SS_UNAVAILABLE;
	}
	s.connection = open_session_bus(s.api);
	if (s.connection == NULL)
		return AKS_SS_UNAVAILABLE;
	bool unknown = false;
	if (!open_session(&s, &unknown)) {
		close_session(&s);
		return unknown ? AKS_SS_UNAVAILABLE : AKS_SS_FAILED;
	}

	int result = AKS_SS_FAILED;
	bool locked = false;
	char *item = find_item(&s, &locked);
	if (item != NULL) {
		if (!locked || unlock(&s, item))
			result = get_secret(&s, item, key) ? AKS_SS_OK : AKS_SS_FAILED;
		else
			result = AKS_SS_LOCKED;
	} else {
		// No key yet: store the candidate (a key used before the wallet was available,
		// or a new one), then read it back, so that it is only used once it is stored.
		uint8_t fresh[AKS_SS_KEY_SIZE];
		if (candidate != NULL)
			memcpy(fresh, candidate, sizeof(fresh));
		else if (CCRandomGenerateBytes(fresh, sizeof(fresh)) != kCCSuccess)
			goto done;
		if (create_item(&s, fresh)) {
			locked = false;
			item = find_item(&s, &locked);
			if (item != NULL && !locked && get_secret(&s, item, key) && memcmp(key, fresh, sizeof(fresh)) == 0) {
				os_log(OS_LOG_DEFAULT, "aks: stored \"%{public}s\" in the desktop's secret store", label);
				result = AKS_SS_OK;
			}
		}
		secure_zero(fresh, sizeof(fresh));
	}
done:
	free(item);
	close_session(&s);
	return result;
}
