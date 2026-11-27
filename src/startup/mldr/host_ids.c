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
// goes through Darling's own system calls. The credentials native libraries send over
// Unix sockets are mapped back (sendmsg below).

#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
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

// Credentials sent over a Unix socket (SCM_CREDENTIALS) must be the sender's own ids as the kernel knows them
// in the sender's namespace, or sendmsg fails with EINVAL; the kernel then gives the receiver the ids as its
// namespace sees them. A native library fills them in with the ids above (the PulseAudio client library
// authenticates so, with getuid() and getgid()), so the host's ids are turned back into this namespace's
// before the message goes out; the receiver gets the host's ids, the ones the library claimed. The caller's
// message is not changed: the control data is copied when it has to be.
EXPORT ssize_t sendmsg(int fd, const struct msghdr *msg, int flags)
{
	if (msg == NULL || msg->msg_control == NULL || msg->msg_controllen == 0)
		return syscall(SYS_sendmsg, fd, msg, flags);

	unsigned int uid = (unsigned int) syscall(SYS_getuid), gid = (unsigned int) syscall(SYS_getgid);
	unsigned int host_uid = uid_translate(), host_gid = gid_translate();
	if (uid == host_uid && gid == host_gid)
		return syscall(SYS_sendmsg, fd, msg, flags);

	int needed = 0;
	for (struct cmsghdr *c = CMSG_FIRSTHDR(msg); c != NULL; c = CMSG_NXTHDR((struct msghdr *) msg, c)) {
		if (c->cmsg_level == SOL_SOCKET && c->cmsg_type == SCM_CREDENTIALS && c->cmsg_len >= CMSG_LEN(sizeof(struct ucred))) {
			struct ucred cred;
			memcpy(&cred, CMSG_DATA(c), sizeof(cred));
			if (cred.uid == host_uid || cred.gid == host_gid)
				needed = 1;
		}
	}
	if (!needed)
		return syscall(SYS_sendmsg, fd, msg, flags);

	char stack[256];
	void *control = msg->msg_controllen <= sizeof(stack) ? stack : malloc(msg->msg_controllen);
	if (control == NULL)
		return syscall(SYS_sendmsg, fd, msg, flags);
	memcpy(control, msg->msg_control, msg->msg_controllen);
	struct msghdr copy = *msg;
	copy.msg_control = control;
	for (struct cmsghdr *c = CMSG_FIRSTHDR(&copy); c != NULL; c = CMSG_NXTHDR(&copy, c)) {
		if (c->cmsg_level == SOL_SOCKET && c->cmsg_type == SCM_CREDENTIALS && c->cmsg_len >= CMSG_LEN(sizeof(struct ucred))) {
			struct ucred cred;
			memcpy(&cred, CMSG_DATA(c), sizeof(cred));
			if (cred.uid == host_uid)
				cred.uid = uid;
			if (cred.gid == host_gid)
				cred.gid = gid;
			memcpy(CMSG_DATA(c), &cred, sizeof(cred));
		}
	}
	ssize_t sent = syscall(SYS_sendmsg, fd, &copy, flags);
	if (control != stack)
		free(control);
	return sent;
}
