/*
 This file is part of Darling.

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

// A routing socket (PF_ROUTE) opens, stays quiet while nothing changes (a non-blocking read gives EAGAIN,
// select does not report it), and can be duplicated and closed; any message it does deliver is a routing
// message of version RTM_VERSION whose length covers it. Passes on macOS 27.2.1. Microsoft Teams' call engine
// opens one to watch the network and took its failure for having none. With an argument (seconds), the test
// also waits that long for a message and prints it (change the network meanwhile).
// Prints PASS/FAIL lines; the exit code is the number of failures.

#include <errno.h>
#include <fcntl.h>
#include <net/if.h>
#include <net/route.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <unistd.h>

static int failures;
#define CHECK(cond, ...) do { if (cond) printf("PASS: "); else { printf("FAIL: "); failures++; } printf(__VA_ARGS__); printf("\n"); } while (0)

static int wellFormed(const unsigned char *buffer, ssize_t length)
{
	const struct rt_msghdr *rtm = (const void *) buffer;
	return length >= 4 && rtm->rtm_version == RTM_VERSION && rtm->rtm_msglen >= 4 && rtm->rtm_msglen <= length;
}

int main(int argc, char **argv)
{
	setvbuf(stdout, NULL, _IONBF, 0);
	int fd = socket(PF_ROUTE, SOCK_RAW, 0);
	CHECK(fd >= 0, "socket(PF_ROUTE, SOCK_RAW, 0) opens (%d, errno %d)", fd, fd < 0 ? errno : 0);
	if (fd < 0)
		return failures;
	int v4 = socket(PF_ROUTE, SOCK_RAW, AF_INET);
	CHECK(v4 >= 0, "a routing socket for AF_INET opens too");
	if (v4 >= 0)
		close(v4);

	fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
	unsigned char buffer[2048];
	ssize_t n;
	// Drain whatever was already queued, checking it.
	int queued = 0, wellformed = 1;
	while ((n = read(fd, buffer, sizeof(buffer))) > 0) {
		queued++;
		wellformed &= wellFormed(buffer, n);
	}
	CHECK(n < 0 && errno == EAGAIN, "with no change, a non-blocking read gives EAGAIN (after %d queued messages)", queued);
	CHECK(wellformed, "queued messages, if any, are routing messages");

	fd_set readable;
	FD_ZERO(&readable);
	FD_SET(fd, &readable);
	struct timeval wait = { 0, 200000 };
	int ready = select(fd + 1, &readable, NULL, NULL, &wait);
	CHECK(ready == 0 || (ready == 1 && (n = recv(fd, buffer, sizeof(buffer), 0)) > 0 && wellFormed(buffer, n)),
	      "select reports it only when a message is there (%d)", ready);

	int copy = dup(fd);
	CHECK(copy >= 0 && read(copy, buffer, sizeof(buffer)) < 0 && errno == EAGAIN, "a dup of it reads the same way");
	if (copy >= 0)
		CHECK(close(copy) == 0, "the dup closes");

	if (argc > 1) {
		fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK);
		FD_ZERO(&readable);
		FD_SET(fd, &readable);
		struct timeval patience = { atoi(argv[1]), 0 };
		if (select(fd + 1, &readable, NULL, NULL, &patience) == 1) {
			n = read(fd, buffer, sizeof(buffer));
			const struct rt_msghdr *rtm = (const void *) buffer;
			printf("message: %zd bytes, type %u, version %u\n", n, n >= 4 ? rtm->rtm_type : 0, n >= 4 ? rtm->rtm_version : 0);
			CHECK(wellFormed(buffer, n), "a change arrives as a routing message");
		} else {
			printf("no change in %s s\n", argv[1]);
		}
	}

	CHECK(close(fd) == 0, "it closes");
	printf(failures ? "FAILED %d\n" : "ALL PASSED\n", failures);
	return failures;
}
