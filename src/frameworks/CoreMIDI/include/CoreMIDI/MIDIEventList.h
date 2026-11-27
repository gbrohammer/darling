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

#ifndef _CoreMIDI_MIDIEventList_H_
#define _CoreMIDI_MIDIEventList_H_

#include <CoreFoundation/CoreFoundation.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef UInt64 MIDITimeStamp;

typedef SInt32 MIDIProtocolID;
enum {
	kMIDIProtocol_1_0 = 1,
	kMIDIProtocol_2_0 = 2,
};

// A list of timestamped Universal MIDI Packets. Both structures are packed to 4 bytes,
// as in the macOS SDK, so that a list can be walked in a plain byte buffer.
#pragma pack(push, 4)
typedef struct MIDIEventPacket {
	MIDITimeStamp timeStamp;
	UInt32 wordCount;
	UInt32 words[64];
} MIDIEventPacket;

typedef struct MIDIEventList {
	MIDIProtocolID protocol;
	UInt32 numPackets;
	MIDIEventPacket packet[1];
} MIDIEventList;
#pragma pack(pop)

// Prepares evtlist for adding events and returns its first packet.
MIDIEventPacket *MIDIEventListInit(MIDIEventList *evtlist, MIDIProtocolID protocol);

// Adds an event of wordCount words at time to the list, which has listSize bytes:
// to curPacket when it has the same time, else in a new packet after it. A packet
// can hold more than the 64 words its array declares. Returns the packet the event
// went into, or NULL if the list has no room.
MIDIEventPacket *MIDIEventListAdd(MIDIEventList *evtlist, ByteCount listSize, MIDIEventPacket *curPacket,
	MIDITimeStamp time, ByteCount wordCount, const UInt32 *words);

#ifdef __cplusplus
}
#endif

#endif
