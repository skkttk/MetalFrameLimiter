// SPDX-License-Identifier: GPL-3.0-only
#ifndef MFL_CONTROL_H
#define MFL_CONTROL_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/*
 * Line-delimited JSON over a Unix domain socket.
 *
 * The plugin is the authoritative server for game control.  In the helper
 * variant the helper connects to game.sock and exposes ui.sock; in the
 * in-process variant the menu app connects directly to game.sock.
 */
@interface MFLControlServer : NSObject
@property(nonatomic, copy, nullable) void (^messageHandler)(NSDictionary *message);
@property(nonatomic, copy, nullable) void (^connectionHandler)(BOOL connected);
- (instancetype)initWithPath:(NSString *)path;
- (BOOL)start;
- (void)stop;
- (void)send:(NSDictionary *)message;
- (BOOL)hasClient;
@end

@interface MFLControlClient : NSObject
@property(nonatomic, copy, nullable) void (^messageHandler)(NSDictionary *message);
@property(nonatomic, copy, nullable) void (^connectionHandler)(BOOL connected);
- (instancetype)initWithPath:(NSString *)path;
- (void)start;
- (void)stop;
- (BOOL)send:(NSDictionary *)message;
- (BOOL)isConnected;
@end

NS_ASSUME_NONNULL_END

#endif
