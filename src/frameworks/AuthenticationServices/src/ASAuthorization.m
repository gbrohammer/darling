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

#import <AuthenticationServices/ASAuthorization.h>
#import <darling-stub-forwarding.h>
#import <AuthenticationServices/ASAuthorizationError.h>

// The domain of the errors ASAuthorizationController reports, as macOS's error messages name it.
NSErrorDomain const ASAuthorizationErrorDomain = @"com.apple.AuthenticationServices.AuthorizationError";

// String values as observed on macOS 26.7.3 (the constants are opaque to callers).
ASAuthorizationScope const ASAuthorizationScopeFullName = @"full_name";
ASAuthorizationScope const ASAuthorizationScopeEmail = @"email";

// Not observed yet: lower-case operation names, in the style of the scope values above.
// To be confirmed by printing the constants on macOS.
ASAuthorizationOpenIDOperation const ASAuthorizationOperationImplicit = @"implicit";
ASAuthorizationOpenIDOperation const ASAuthorizationOperationLogin = @"login";
ASAuthorizationOpenIDOperation const ASAuthorizationOperationRefresh = @"refresh";
ASAuthorizationOpenIDOperation const ASAuthorizationOperationLogout = @"logout";

@implementation ASAuthorization

- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector
{
    return [super methodSignatureForSelector: aSelector] ?: DarlingStubMethodSignature(aSelector);
}

- (void)forwardInvocation:(NSInvocation *)anInvocation
{
    DarlingStubForwardInvocation(self, anInvocation);
}

+ (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector
{
    return [super methodSignatureForSelector: aSelector] ?: DarlingStubMethodSignature(aSelector);
}

+ (void)forwardInvocation:(NSInvocation *)anInvocation
{
    DarlingStubForwardInvocation(self, anInvocation);
}

@end
