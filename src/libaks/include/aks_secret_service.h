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

#ifndef AKS_SECRET_SERVICE_H
#define AKS_SECRET_SERVICE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define AKS_SS_KEY_SIZE 32

enum {
	AKS_SS_OK = 0,
	// No Secret Service on the session bus (or no session bus): a headless setup.
	AKS_SS_UNAVAILABLE = -1,
	// The store is there but the key is locked and was not unlocked (prompt dismissed).
	AKS_SS_LOCKED = -2,
	// The store is there but the key could not be read or stored.
	AKS_SS_FAILED = -3,
};

/*
 * Reads the keychain's key-encryption key (AKS_SS_KEY_SIZE bytes) from the desktop's
 * secret store into key. When the store has none yet, it stores candidate (if not
 * NULL, a key used before the store was available) or a new random key, reads it back
 * and returns that. An existing key is never replaced. May show the desktop's unlock
 * prompt and wait for the user. Not thread-safe; the caller serializes.
 */
int aks_secret_service_get_key(uint8_t *key, const uint8_t *candidate);

// The same for any of Darling's secrets of AKS_SS_KEY_SIZE bytes, told apart by `type`
// (the item's type attribute; application is "darling"), stored under `label` when it is
// created. For C++ callers too.
int aks_secret_service_get_secret(const char *type, const char *label, uint8_t *secret, const uint8_t *candidate);

#ifdef __cplusplus
}
#endif

#endif
