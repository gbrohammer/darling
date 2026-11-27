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
	if (evtlist == NULL || curPacket == NULL || (wordCount > 0 && words == NULL))
		return NULL;
	// An event of no words changes nothing: the current packet stays as it is (observed
	// on macOS 27.2.1, also when the list is empty).
	if (wordCount == 0)
		return curPacket;
	char *start = (char *) evtlist;
	char *end = start + listSize;

	// An event at the time of the current packet joins it. A packet is not limited to the 64
	// words of its declared array, only by the size of the list (observed on macOS 27.2.1).
	if (evtlist->numPackets > 0 && curPacket->timeStamp == time) {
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
