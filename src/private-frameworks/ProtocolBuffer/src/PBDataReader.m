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

#import <ProtocolBuffer/PBDataReader.h>
#import <ProtocolBuffer/PBConstants.h>
#include <string.h>

// Wire types (https://protobuf.dev/programming-guides/encoding/#structure).
enum { WIRE_VARINT = 0, WIRE_FIXED64 = 1, WIRE_LENGTH = 2, WIRE_START_GROUP = 3, WIRE_END_GROUP = 4, WIRE_FIXED32 = 5 };

@implementation PBDataReader

- (instancetype)initWithData:(NSData *)data {
    if ((self = [super init]) != nil) {
        _data = [data copy];
        _bytes = (const uint8_t *) _data.bytes;
        _length = _data.length;
    }
    return self;
}

- (instancetype)init {
    return [self initWithData:[NSData data]];
}

- (void)dealloc {
    [_data release];
    [super dealloc];
}

- (NSData *)data {
    return _data;
}

- (NSUInteger)position {
    return _pos;
}

- (BOOL)hasMoreData {
    return PBReaderHasMoreData(self);
}

- (BOOL)hasError {
    return _error;
}

@end

BOOL PBReaderHasMoreData(PBDataReader *r) {
    return !r->_error && r->_pos < r->_length;
}

BOOL PBReaderHasError(PBDataReader *r) {
    return r->_error;
}

static uint64_t readVarint(PBDataReader *r) {
    uint64_t value = 0;
    for (unsigned shift = 0; shift < 64; shift += 7) {
        if (r->_pos >= r->_length) {
            r->_error = YES;
            return 0;
        }
        uint8_t byte = r->_bytes[r->_pos++];
        value |= (uint64_t) (byte & 0x7f) << shift;
        if (!(byte & 0x80))
            return value;
    }
    r->_error = YES; // more than ten bytes
    return 0;
}

static BOOL take(PBDataReader *r, void *out, NSUInteger count) {
    if (r->_error || r->_length - r->_pos < count || r->_pos > r->_length) {
        r->_error = YES;
        if (out)
            memset(out, 0, count);
        return NO;
    }
    if (out)
        memcpy(out, r->_bytes + r->_pos, count);
    r->_pos += count;
    return YES;
}

void PBReaderReadTag32AndType(PBDataReader *r, uint32_t *tag, uint8_t *type) {
    uint64_t key = readVarint(r);
    uint8_t wire = (uint8_t) (key & 7);
    if (tag)
        *tag = (uint32_t) (key >> 3);
    if (type)
        *type = wire == WIRE_END_GROUP ? TYPE_END_GROUP : wire;
}

BOOL PBReaderReadBOOL(PBDataReader *r) { return readVarint(r) != 0; }
uint32_t PBReaderReadUint32(PBDataReader *r) { return (uint32_t) readVarint(r); }
int32_t PBReaderReadInt32(PBDataReader *r) { return (int32_t) readVarint(r); }
uint64_t PBReaderReadUint64(PBDataReader *r) { return readVarint(r); }
int64_t PBReaderReadInt64(PBDataReader *r) { return (int64_t) readVarint(r); }

int32_t PBReaderReadSint32(PBDataReader *r) {
    uint32_t v = (uint32_t) readVarint(r);
    return (int32_t) ((v >> 1) ^ (~(v & 1) + 1));
}

int64_t PBReaderReadSint64(PBDataReader *r) {
    uint64_t v = readVarint(r);
    return (int64_t) ((v >> 1) ^ (~(v & 1) + 1));
}

uint32_t PBReaderReadFixed32(PBDataReader *r) {
    uint8_t b[4];
    take(r, b, 4);
    return (uint32_t) b[0] | (uint32_t) b[1] << 8 | (uint32_t) b[2] << 16 | (uint32_t) b[3] << 24;
}

uint64_t PBReaderReadFixed64(PBDataReader *r) {
    uint8_t b[8];
    take(r, b, 8);
    uint64_t v = 0;
    for (int i = 7; i >= 0; i--)
        v = v << 8 | b[i];
    return v;
}

int32_t PBReaderReadSfixed32(PBDataReader *r) { return (int32_t) PBReaderReadFixed32(r); }
int64_t PBReaderReadSfixed64(PBDataReader *r) { return (int64_t) PBReaderReadFixed64(r); }

float PBReaderReadFloat(PBDataReader *r) {
    uint32_t bits = PBReaderReadFixed32(r);
    float f;
    memcpy(&f, &bits, sizeof(f));
    return f;
}

double PBReaderReadDouble(PBDataReader *r) {
    uint64_t bits = PBReaderReadFixed64(r);
    double d;
    memcpy(&d, &bits, sizeof(d));
    return d;
}

// The bytes of a length-delimited value, or NULL (and an error).
static const uint8_t *readLengthDelimited(PBDataReader *r, NSUInteger *count) {
    uint64_t length = readVarint(r);
    if (r->_error || length > r->_length - r->_pos) {
        r->_error = YES;
        *count = 0;
        return NULL;
    }
    const uint8_t *bytes = r->_bytes + r->_pos;
    r->_pos += (NSUInteger) length;
    *count = (NSUInteger) length;
    return bytes;
}

NSData *PBReaderReadData(PBDataReader *r) {
    NSUInteger count;
    const uint8_t *bytes = readLengthDelimited(r, &count);
    return bytes ? [NSData dataWithBytes:bytes length:count] : nil;
}

NSString *PBReaderReadString(PBDataReader *r) {
    NSUInteger count;
    const uint8_t *bytes = readLengthDelimited(r, &count);
    if (bytes == NULL)
        return nil;
    NSString *string = [[NSString alloc] initWithBytes:bytes length:count encoding:NSUTF8StringEncoding];
    return [string autorelease];
}

BOOL PBReaderPlaceMark(PBDataReader *r, PBDataReaderMark *mark) {
    uint64_t length = readVarint(r);
    if (r->_error || length > r->_length - r->_pos) {
        r->_error = YES;
        return NO;
    }
    mark->length = r->_length; // the enclosing limit, restored by PBReaderRecallMark
    mark->offset = r->_pos;
    r->_length = r->_pos + (NSUInteger) length;
    return YES;
}

void PBReaderRecallMark(PBDataReader *r, const PBDataReaderMark *mark) {
    // The embedded message ends at the limit it was given, read or not.
    r->_pos = r->_length;
    r->_length = mark->length;
}

BOOL PBReaderSkipValueWithTag(PBDataReader *r, uint32_t tag, uint8_t type) {
    switch (type) {
    case WIRE_VARINT:
        readVarint(r);
        break;
    case WIRE_FIXED64:
        take(r, NULL, 8);
        break;
    case WIRE_FIXED32:
        take(r, NULL, 4);
        break;
    case WIRE_LENGTH: {
        NSUInteger count;
        readLengthDelimited(r, &count);
        break;
    }
    case WIRE_START_GROUP:
        // Fields until the group's end, which has the same number.
        for (;;) {
            uint32_t innerTag;
            uint8_t innerType;
            if (!PBReaderHasMoreData(r)) {
                r->_error = YES;
                break;
            }
            PBReaderReadTag32AndType(r, &innerTag, &innerType);
            if (r->_error)
                break;
            if (innerType == TYPE_END_GROUP) {
                if (innerTag != tag)
                    r->_error = YES;
                break;
            }
            if (!PBReaderSkipValueWithTag(r, innerTag, innerType))
                break;
        }
        break;
    default:
        r->_error = YES;
    }
    return !r->_error;
}

uint16_t PBReaderReadBigEndianFixed16(PBDataReader *r) {
    uint8_t b[2];
    take(r, b, 2);
    return (uint16_t) (b[0] << 8 | b[1]);
}

uint32_t PBReaderReadBigEndianFixed32(PBDataReader *r) {
    uint8_t b[4];
    take(r, b, 4);
    return (uint32_t) b[0] << 24 | (uint32_t) b[1] << 16 | (uint32_t) b[2] << 8 | b[3];
}

uint64_t PBReaderReadBigEndianFixed64(PBDataReader *r) {
    uint8_t b[8];
    take(r, b, 8);
    uint64_t v = 0;
    for (int i = 0; i < 8; i++)
        v = v << 8 | b[i];
    return v;
}
