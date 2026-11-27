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

#import <ProtocolBuffer/PBDataWriter.h>
#import <ProtocolBuffer/PBCodable.h>

enum { WIRE_VARINT = 0, WIRE_FIXED64 = 1, WIRE_LENGTH = 2, WIRE_FIXED32 = 5 };

@implementation PBDataWriter

- (instancetype)init {
    if ((self = [super init]) != nil)
        _data = [[NSMutableData alloc] init];
    return self;
}

- (void)dealloc {
    [_data release];
    [super dealloc];
}

- (NSData *)immutableData {
    return [[_data copy] autorelease];
}

- (NSData *)data {
    return [self immutableData];
}

@end

static void writeVarint(PBDataWriter *w, uint64_t value) {
    uint8_t buffer[10];
    unsigned count = 0;
    do {
        uint8_t byte = value & 0x7f;
        value >>= 7;
        buffer[count++] = byte | (value ? 0x80 : 0);
    } while (value);
    [w->_data appendBytes:buffer length:count];
}

static void writeKey(PBDataWriter *w, uint32_t tag, unsigned wire) {
    writeVarint(w, (uint64_t) tag << 3 | wire);
}

static void writeFixed32(PBDataWriter *w, uint32_t v) {
    uint8_t b[4] = { v, v >> 8, v >> 16, v >> 24 };
    [w->_data appendBytes:b length:4];
}

static void writeFixed64(PBDataWriter *w, uint64_t v) {
    uint8_t b[8];
    for (int i = 0; i < 8; i++)
        b[i] = (uint8_t) (v >> (8 * i));
    [w->_data appendBytes:b length:8];
}

static void writeBytes(PBDataWriter *w, uint32_t tag, const void *bytes, NSUInteger length) {
    writeKey(w, tag, WIRE_LENGTH);
    writeVarint(w, length);
    if (length)
        [w->_data appendBytes:bytes length:length];
}

void PBDataWriterWriteStringField(PBDataWriter *w, NSString *string, uint32_t tag) {
    NSData *utf8 = [string dataUsingEncoding:NSUTF8StringEncoding];
    writeBytes(w, tag, utf8.bytes, utf8.length);
}

void PBDataWriterWriteDataField(PBDataWriter *w, NSData *value, uint32_t tag) {
    writeBytes(w, tag, value.bytes, value.length);
}

void PBDataWriterWriteBOOLField(PBDataWriter *w, BOOL value, uint32_t tag) {
    writeKey(w, tag, WIRE_VARINT);
    writeVarint(w, value ? 1 : 0);
}

// Negative int32 values are sign-extended to ten bytes, as protobuf does.
void PBDataWriterWriteInt32Field(PBDataWriter *w, int32_t value, uint32_t tag) {
    writeKey(w, tag, WIRE_VARINT);
    writeVarint(w, (uint64_t) (int64_t) value);
}

void PBDataWriterWriteInt64Field(PBDataWriter *w, int64_t value, uint32_t tag) {
    writeKey(w, tag, WIRE_VARINT);
    writeVarint(w, (uint64_t) value);
}

void PBDataWriterWriteUint32Field(PBDataWriter *w, uint32_t value, uint32_t tag) {
    writeKey(w, tag, WIRE_VARINT);
    writeVarint(w, value);
}

void PBDataWriterWriteUint64Field(PBDataWriter *w, uint64_t value, uint32_t tag) {
    writeKey(w, tag, WIRE_VARINT);
    writeVarint(w, value);
}

void PBDataWriterWriteSint32Field(PBDataWriter *w, int32_t value, uint32_t tag) {
    writeKey(w, tag, WIRE_VARINT);
    writeVarint(w, (uint32_t) ((uint32_t) value << 1) ^ (uint32_t) (value >> 31));
}

void PBDataWriterWriteSint64Field(PBDataWriter *w, int64_t value, uint32_t tag) {
    writeKey(w, tag, WIRE_VARINT);
    writeVarint(w, ((uint64_t) value << 1) ^ (uint64_t) (value >> 63));
}

void PBDataWriterWriteFixed32Field(PBDataWriter *w, uint32_t value, uint32_t tag) {
    writeKey(w, tag, WIRE_FIXED32);
    writeFixed32(w, value);
}

void PBDataWriterWriteFixed64Field(PBDataWriter *w, uint64_t value, uint32_t tag) {
    writeKey(w, tag, WIRE_FIXED64);
    writeFixed64(w, value);
}

void PBDataWriterWriteSfixed32Field(PBDataWriter *w, int32_t value, uint32_t tag) {
    PBDataWriterWriteFixed32Field(w, (uint32_t) value, tag);
}

void PBDataWriterWriteSfixed64Field(PBDataWriter *w, int64_t value, uint32_t tag) {
    PBDataWriterWriteFixed64Field(w, (uint64_t) value, tag);
}

void PBDataWriterWriteFloatField(PBDataWriter *w, float value, uint32_t tag) {
    uint32_t bits;
    memcpy(&bits, &value, sizeof(bits));
    PBDataWriterWriteFixed32Field(w, bits, tag);
}

void PBDataWriterWriteDoubleField(PBDataWriter *w, double value, uint32_t tag) {
    uint64_t bits;
    memcpy(&bits, &value, sizeof(bits));
    PBDataWriterWriteFixed64Field(w, bits, tag);
}

void PBDataWriterWriteSubmessage(PBDataWriter *w, PBCodable *codable, uint32_t tag) {
    PBDataWriter *inner = [[PBDataWriter alloc] init];
    [codable writeTo:inner];
    writeBytes(w, tag, inner->_data.bytes, inner->_data.length);
    [inner release];
}

void PBDataWriterWriteBareVarint(PBDataWriter *w, uint64_t value) {
    writeVarint(w, value);
}
