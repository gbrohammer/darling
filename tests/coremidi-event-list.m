// Copyright (C) 2026 Darling Developers
//
// MIDIEventListInit prepares an event list and returns its first packet;
// MIDIEventListAdd adds an event to the current packet or a new one after it,
// and returns NULL when the list has no room:
// https://developer.apple.com/documentation/coremidi/1652117-midieventlistinit
// https://developer.apple.com/documentation/coremidi/1652105-midieventlistadd
// Observed on macOS 27.2.1: an event at the current packet's time joins that
// packet; a packet is not limited to the 64 words of its declared array, only
// by the size of the list; an event of no words changes nothing. (Chromium's media/midi/midi_manager_mac.cc builds its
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
	UInt32 many[128] = { 0 };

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

	// a packet may hold more than 64 words; only the list's size limits it
	MIDIEventPacket *big = MIDIEventListAdd(list, sizeof storage, next, 300, 65, many);
	CHECK(big != NULL && big->wordCount == 65 && list->numPackets == 3);
	MIDIEventPacket *joined = MIDIEventListAdd(list, sizeof storage, big, 300, 1, &noteOn);
	CHECK(joined == big && big->wordCount == 66 && list->numPackets == 3);

	// a list exactly the size of its packet fits it; one word short does not
	size_t room = offsetof(MIDIEventList, packet) + offsetof(MIDIEventPacket, words) + 4 * sizeof(UInt32);
	packet = MIDIEventListInit(list, kMIDIProtocol_2_0);
	CHECK(MIDIEventListAdd(list, room, packet, 0, 4, many) != NULL);
	packet = MIDIEventListInit(list, kMIDIProtocol_2_0);
	CHECK(MIDIEventListAdd(list, room, packet, 0, 5, many) == NULL);
	CHECK(list->protocol == kMIDIProtocol_2_0 && list->numPackets == 0);

	// an event of no words changes nothing: the current packet comes back, not counted
	packet = MIDIEventListInit(list, kMIDIProtocol_1_0);
	CHECK(MIDIEventListAdd(list, sizeof storage, packet, 0, 0, many) == packet && list->numPackets == 0);
	packet = MIDIEventListAdd(list, sizeof storage, packet, 1, 1, &noteOn);
	CHECK(MIDIEventListAdd(list, sizeof storage, packet, 2, 0, many) == packet && list->numPackets == 1);

	printf(failures ? "FAILED\n" : "PASSED\n");
	return failures != 0;
}
