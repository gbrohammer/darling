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

// A copy of AVFoundation's DarlingPipeWire.h with the functions screen capture adds (a portal's remote is
// reached through a descriptor). PipeWire's headers (and SPA's, header-only C) compiled for Darwin. They are written for Linux: these
// definitions stand in for the Linux headers they include, and the functions of libpipewire are reached
// through a table filled from Darling's wrapper of the host library (DarlingPipeWireLoad()).

#ifndef SCK_PIPEWIRE_H
#define SCK_PIPEWIRE_H

#include <xlocale.h> // locale_t, newlocale(), for spa/utils/string.h

// spa/utils/endian.h includes Linux's <endian.h> and <byteswap.h>.
#define SPA_ENDIAN_H
#define __LITTLE_ENDIAN 1234
#define __BIG_ENDIAN 4321
#define __BYTE_ORDER __LITTLE_ENDIAN
#define bswap_16 __builtin_bswap16
#define bswap_32 __builtin_bswap32
#define bswap_64 __builtin_bswap64
// Linux error numbers the headers name and Darwin lacks (libpipewire returns Linux numbers).
#ifndef ECHRNG
#define ECHRNG 44
#endif

#include <pipewire/pipewire.h>
#include <spa/param/video/format-utils.h>
#include <spa/param/buffers.h>

#define DARLING_PIPEWIRE_FUNCTIONS(X) \
	X(init, void, (int*, char***)) \
	X(main_loop_new, struct pw_main_loop*, (const struct spa_dict*)) \
	X(main_loop_get_loop, struct pw_loop*, (struct pw_main_loop*)) \
	X(context_new, struct pw_context*, (struct pw_loop*, struct pw_properties*, size_t)) \
	X(context_connect, struct pw_core*, (struct pw_context*, struct pw_properties*, size_t)) \
	X(context_connect_fd, struct pw_core*, (struct pw_context*, int, struct pw_properties*, size_t)) \
	X(context_destroy, void, (struct pw_context*)) \
	X(core_disconnect, int, (struct pw_core*)) \
	X(main_loop_destroy, void, (struct pw_main_loop*)) \
	X(properties_new, struct pw_properties*, (const char*, ...)) \
	X(proxy_add_object_listener, void, (struct pw_proxy*, struct spa_hook*, const void*, void*)) \
	X(proxy_destroy, void, (struct pw_proxy*)) \
	X(stream_new, struct pw_stream*, (struct pw_core*, const char*, struct pw_properties*)) \
	X(stream_add_listener, void, (struct pw_stream*, struct spa_hook*, const struct pw_stream_events*, void*)) \
	X(stream_connect, int, (struct pw_stream*, enum spa_direction, uint32_t, enum pw_stream_flags, const struct spa_pod**, uint32_t)) \
	X(stream_update_params, int, (struct pw_stream*, const struct spa_pod**, uint32_t)) \
	X(stream_dequeue_buffer, struct pw_buffer*, (struct pw_stream*)) \
	X(stream_queue_buffer, int, (struct pw_stream*, struct pw_buffer*)) \
	X(stream_disconnect, int, (struct pw_stream*)) \
	X(stream_destroy, void, (struct pw_stream*))

struct darling_pipewire
{
#define DARLING_PIPEWIRE_DECLARE(name, ret, args) ret (*name) args;
	DARLING_PIPEWIRE_FUNCTIONS(DARLING_PIPEWIRE_DECLARE)
#undef DARLING_PIPEWIRE_DECLARE
};

// The functions of the host's libpipewire, or NULL when it is not there. Thread-safe.
const struct darling_pipewire *SCKPipeWireLoad(void);

#endif
