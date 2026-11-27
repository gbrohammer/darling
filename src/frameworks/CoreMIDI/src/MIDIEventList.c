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

#include <CoreMIDI/MIDIEventList.h>
#include <stddef.h>
#include <string.h>

// The number of words a packet can hold (the size of its words array).
#define MAX_PACKET_WORDS (sizeof(((MIDIEventPacket *) 0)->words) / sizeof(UInt32))

MIDIEventPacket *MIDIEventListInit(MIDIEventList *evtlist, MIDIProtocolID protocol)
{
	if (evtlist == NULL)
		return NULL;
	evtlist->protocol = protocol;
	evtlist->numPackets = 0;
	return &evtlist->packet[0];
}

// The bytes a packet of wordCount words takes in the list.
static size_t packetSize(size_t wordCount)
{
	return offsetof(MIDIEventPacket, words) + wordCount * sizeof(UInt32);
}

MIDIEventPacket *MIDIEventListAdd(MIDIEventList *evtlist, ByteCount listSize, MIDIEventPacket *curPacket,
	MIDITimeStamp time, ByteCount wordCount, const UInt32 *words)
{
	if (evtlist == NULL || curPacket == NULL || (wordCount > 0 && words == NULL) || wordCount > MAX_PACKET_WORDS)
		return NULL;
	char *start = (char *) evtlist;
	char *end = start + listSize;

	// An event at the time of the current packet joins it while the packet has room.
	if (evtlist->numPackets > 0 && curPacket->timeStamp == time &&
		curPacket->wordCount + wordCount <= MAX_PACKET_WORDS) {
		char *packetEnd = (char *) curPacket + packetSize(curPacket->wordCount + wordCount);
		if (packetEnd <= end) {
			memcpy(&curPacket->words[curPacket->wordCount], words, wordCount * sizeof(UInt32));
			curPacket->wordCount += (UInt32) wordCount;
			return curPacket;
		}
	}

	// Otherwise it starts a packet: the list's first, or the one after the current packet.
	MIDIEventPacket *packet = evtlist->numPackets == 0
		? curPacket
		: (MIDIEventPacket *) ((char *) curPacket + packetSize(curPacket->wordCount));
	if ((char *) packet < start || (char *) packet + packetSize(wordCount) > end)
		return NULL;
	packet->timeStamp = time;
	packet->wordCount = (UInt32) wordCount;
	memcpy(packet->words, words, wordCount * sizeof(UInt32));
	evtlist->numPackets++;
	return packet;
}
