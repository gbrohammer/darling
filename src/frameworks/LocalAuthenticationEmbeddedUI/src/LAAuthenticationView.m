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

#import <LocalAuthenticationEmbeddedUI/LAAuthenticationView.h>

// Darling has no biometric sensor, so there is no authentication UI to embed: the view
// keeps its context and control size and draws nothing. Evaluating a policy on the
// context behaves as LAContext does without the view.
@implementation LAAuthenticationView

@synthesize context = _context;
@synthesize controlSize = _controlSize;

- (instancetype)initWithContext:(LAContext *)context
{
	return [self initWithContext:context controlSize:NSControlSizeRegular];
}

- (instancetype)initWithContext:(LAContext *)context controlSize:(NSControlSize)controlSize
{
	self = [super initWithFrame:NSZeroRect];
	if (self != nil)
	{
		_context = [context retain];
		_controlSize = controlSize;
	}
	return self;
}

- (void)dealloc
{
	[_context release];
	[super dealloc];
}

@end
