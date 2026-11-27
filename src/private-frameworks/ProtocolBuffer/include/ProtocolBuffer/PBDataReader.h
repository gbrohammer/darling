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

// Reads the protocol buffer wire format (https://protobuf.dev/programming-guides/encoding/)
// for the code protocol buffer compilers generate for ProtocolBuffer.framework: a loop of
// PBReaderReadTag32AndType and typed reads, with marks around embedded messages.

#ifndef _PBDATAREADER_H_
#define _PBDATAREADER_H_

#include <Foundation/Foundation.h>

// The limit a mark saves while an embedded message is read (see PBReaderPlaceMark).
typedef struct {
	NSUInteger length;
	NSUInteger offset;
} PBDataReaderMark;

@interface PBDataReader : NSObject {
@public
	NSData *_data;
	const uint8_t *_bytes;
	NSUInteger _pos;
	NSUInteger _length; // the end of what may be read: the data, or an embedded message
	BOOL _error;
}
- (instancetype)initWithData:(NSData *)data;
@property (readonly) NSData *data;
@property (readonly) NSUInteger position;
- (BOOL)hasMoreData;
- (BOOL)hasError;
@end

#ifdef __cplusplus
extern "C" {
#endif

BOOL PBReaderHasMoreData(PBDataReader *reader);
BOOL PBReaderHasError(PBDataReader *reader);
// The next field's number (tag) and wire type; TYPE_END_GROUP for the end of a group.
void PBReaderReadTag32AndType(PBDataReader *reader, uint32_t *tag, uint8_t *type);
BOOL PBReaderReadBOOL(PBDataReader *reader);
uint32_t PBReaderReadUint32(PBDataReader *reader);
int32_t PBReaderReadInt32(PBDataReader *reader);
uint64_t PBReaderReadUint64(PBDataReader *reader);
int64_t PBReaderReadInt64(PBDataReader *reader);
int32_t PBReaderReadSint32(PBDataReader *reader);
int64_t PBReaderReadSint64(PBDataReader *reader);
uint32_t PBReaderReadFixed32(PBDataReader *reader);
uint64_t PBReaderReadFixed64(PBDataReader *reader);
int32_t PBReaderReadSfixed32(PBDataReader *reader);
int64_t PBReaderReadSfixed64(PBDataReader *reader);
float PBReaderReadFloat(PBDataReader *reader);
double PBReaderReadDouble(PBDataReader *reader);
NSString *PBReaderReadString(PBDataReader *reader);
NSData *PBReaderReadData(PBDataReader *reader);
// Reads an embedded message's length and limits reading to it; the mark keeps the limit
// that PBReaderRecallMark restores after the message was read.
BOOL PBReaderPlaceMark(PBDataReader *reader, PBDataReaderMark *mark);
void PBReaderRecallMark(PBDataReader *reader, const PBDataReaderMark *mark);
// Skips the value of a field the reader does not know.
BOOL PBReaderSkipValueWithTag(PBDataReader *reader, uint32_t tag, uint8_t type);
uint16_t PBReaderReadBigEndianFixed16(PBDataReader *reader);
uint32_t PBReaderReadBigEndianFixed32(PBDataReader *reader);
uint64_t PBReaderReadBigEndianFixed64(PBDataReader *reader);

#ifdef __cplusplus
}
#endif

#endif // _PBDATAREADER_H_
