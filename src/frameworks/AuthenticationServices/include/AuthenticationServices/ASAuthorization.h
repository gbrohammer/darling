/*
 This file is part of Darling.

 Copyright (C) 2022 Darling Team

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

#include <Foundation/Foundation.h>

#include <AuthenticationServices/ASAuthorizationCredential.h>

typedef NSString *ASAuthorizationScope NS_TYPED_ENUM;

extern ASAuthorizationScope const ASAuthorizationScopeFullName;
extern ASAuthorizationScope const ASAuthorizationScopeEmail;

// The OpenID operation an ASAuthorizationOpenIDRequest asks for.
typedef NSString *ASAuthorizationOpenIDOperation NS_TYPED_EXTENSIBLE_ENUM;
extern ASAuthorizationOpenIDOperation const ASAuthorizationOperationImplicit;
extern ASAuthorizationOpenIDOperation const ASAuthorizationOperationLogin;
extern ASAuthorizationOpenIDOperation const ASAuthorizationOperationRefresh;
extern ASAuthorizationOpenIDOperation const ASAuthorizationOperationLogout;

@interface ASAuthorization : NSObject
@property(nonatomic, readonly, strong) id<ASAuthorizationCredential> credential;
@end
