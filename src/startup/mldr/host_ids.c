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

// The user and group ids that native (Linux) libraries see.
//
// In a rootless prefix, Darling runs in a user namespace that maps only the user's
// own id to 0 (startup/darling.c writes "0 <uid> 1" to uid_map). Native libraries
// loaded into a Darling process (the wrap_elf wrappers: libdbus, libpulse, ...) talk
// to the host's services, which know the user by the host id: the D-Bus session bus
// compares the id a client claims in AUTH EXTERNAL with the socket's credentials (the
// host id) and rejects 0; per-user paths are /run/user/<host id>. These definitions,
// exported by mldr, take precedence for the libraries mldr loads later; they give the
// id as the parent namespace sees it. Guest (Mach-O) code is unaffected: its getuid
// goes through Darling's own system calls.

#define _GNU_SOURCE
#include <stdio.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <unistd.h>

#define EXPORT __attribute__((visibility("default")))

// The id that id (in this namespace) has in the parent namespace according to the
// map file; id itself when the file cannot be read or does not map it.
static unsigned int to_host_id(const char *map_path, unsigned int id)
{
	FILE *map = fopen(map_path, "re");
	if (map == NULL)
		return id;
	unsigned long inside, outside, count;
	unsigned int result = id;
	while (fscanf(map, "%lu %lu %lu", &inside, &outside, &count) == 3) {
		if (id >= inside && id - inside < count) {
			result = (unsigned int) (outside + (id - inside));
			break;
		}
	}
	fclose(map);
	return result;
}

// The translation is cached per id: a Darling process does not change its ids, but the
// cache is keyed by the namespace id so that a change would still be seen.
#define CACHED(name, map, sysno) \
	static unsigned int name##_last_id = (unsigned int) -1, name##_last_host; \
	static unsigned int name##_translate(void) \
	{ \
		unsigned int id = (unsigned int) syscall(sysno); \
		if (__atomic_load_n(&name##_last_id, __ATOMIC_ACQUIRE) != id) { \
			name##_last_host = to_host_id(map, id); \
			__atomic_store_n(&name##_last_id, id, __ATOMIC_RELEASE); \
		} \
		return name##_last_host; \
	}

CACHED(uid, "/proc/self/uid_map", SYS_getuid)
CACHED(euid, "/proc/self/uid_map", SYS_geteuid)
CACHED(gid, "/proc/self/gid_map", SYS_getgid)
CACHED(egid, "/proc/self/gid_map", SYS_getegid)

EXPORT uid_t getuid(void) { return (uid_t) uid_translate(); }
EXPORT uid_t geteuid(void) { return (uid_t) euid_translate(); }
EXPORT gid_t getgid(void) { return (gid_t) gid_translate(); }
EXPORT gid_t getegid(void) { return (gid_t) egid_translate(); }
