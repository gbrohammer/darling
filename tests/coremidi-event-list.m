// Copyright (C) 2026 Darling Developers
//
// MIDIEventListInit prepares an event list and returns its first packet;
// MIDIEventListAdd adds an event to the current packet or a new one after it,
// and returns NULL when the list has no room:
// https://developer.apple.com/documentation/coremidi/1652117-midieventlistinit
// https://developer.apple.com/documentation/coremidi/1652105-midieventlistadd
// An event at the current packet's time joins that packet while it has room,
// as MIDIPacketListAdd documents for packet lists; to be confirmed on macOS
// for event lists. (Chromium's media/midi/midi_manager_mac.cc builds its
// output this way.)

#include <CoreMIDI/CoreMIDI.h>
#include <stddef.h>
#include <stdio.h>

static int failures;
#define CHECK(c) do { if (!(c)) { printf("FAIL line %d: %s\n", __LINE__, #c); failures++; } } while (0)

int main(void)
{
	union {
		MIDIEventList list;
		char bytes[1024];
	} storage;
	MIDIEventList *list = &storage.list;
	UInt32 noteOn = 0x20903c64, noteOff = 0x20803c00;
	UInt32 many[64] = { 0 };

	MIDIEventPacket *packet = MIDIEventListInit(list, kMIDIProtocol_1_0);
	CHECK(packet == &list->packet[0]);
	CHECK(list->protocol == kMIDIProtocol_1_0 && list->numPackets == 0);

	// the first event fills the first packet
	packet = MIDIEventListAdd(list, sizeof storage, packet, 100, 1, &noteOn);
	CHECK(packet == &list->packet[0]);
	CHECK(list->numPackets == 1 && packet->timeStamp == 100 && packet->wordCount == 1 && packet->words[0] == noteOn);

	// an event at the same time joins it
	MIDIEventPacket *same = MIDIEventListAdd(list, sizeof storage, packet, 100, 1, &noteOff);
	CHECK(same == packet && list->numPackets == 1 && packet->wordCount == 2 && packet->words[1] == noteOff);

	// an event at another time starts the next packet, right after the current one's words
	MIDIEventPacket *next = MIDIEventListAdd(list, sizeof storage, packet, 200, 1, &noteOff);
	CHECK(next == (MIDIEventPacket *) ((char *) packet + offsetof(MIDIEventPacket, words) + 2 * sizeof(UInt32)));
	CHECK(list->numPackets == 2 && next->timeStamp == 200 && next->wordCount == 1);

	// more words than a packet holds, and a list without room, give NULL
	CHECK(MIDIEventListAdd(list, sizeof storage, next, 300, 65, many) == NULL);
	CHECK(MIDIEventListAdd(list, offsetof(MIDIEventList, packet) + 8, MIDIEventListInit(list, kMIDIProtocol_2_0),
		0, 64, many) == NULL);
	CHECK(list->protocol == kMIDIProtocol_2_0 && list->numPackets == 0);

	// a full 64-word packet fits when the list is large enough
	packet = MIDIEventListInit(list, kMIDIProtocol_1_0);
	packet = MIDIEventListAdd(list, sizeof storage, packet, 0, 64, many);
	CHECK(packet != NULL && packet->wordCount == 64);
	// and a further event at its time cannot join it, so it starts a new packet
	MIDIEventPacket *after = MIDIEventListAdd(list, sizeof storage, packet, 0, 1, &noteOn);
	CHECK(after != NULL && after != packet && list->numPackets == 2);

	printf(failures ? "FAILED\n" : "PASSED\n");
	return failures != 0;
}
