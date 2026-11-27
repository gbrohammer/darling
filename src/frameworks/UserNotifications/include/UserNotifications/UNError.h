/*
 This file is part of Darling.

 Copyright (C) 2021 Lubos Dolezel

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

#import <Foundation/Foundation.h>

extern NSErrorDomain const UNErrorDomain;

typedef NS_ERROR_ENUM(UNErrorDomain, UNErrorCode) {
	UNErrorCodeNotificationsNotAllowed = 1,
	UNErrorCodeAttachmentInvalidURL = 100,
	UNErrorCodeAttachmentUnrecognizedType,
	UNErrorCodeAttachmentInvalidFileSize,
	UNErrorCodeAttachmentNotInDataStore,
	UNErrorCodeAttachmentMoveIntoDataStoreFailed,
	UNErrorCodeAttachmentCorrupt,
	UNErrorCodeNotificationInvalidNoDate = 1400,
	UNErrorCodeNotificationInvalidNoContent,
	UNErrorCodeContentProvidingObjectNotAllowed = 1500,
	UNErrorCodeContentProvidingInvalid = 1501,
	UNErrorCodeBadgeInputInvalid = 1600,
};
