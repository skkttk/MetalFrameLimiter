// SPDX-License-Identifier: GPL-3.0-only
#import "mfl_control.h"

#import <arpa/inet.h>
#import <errno.h>
#import <fcntl.h>
#import <netinet/in.h>
#import <sys/socket.h>
#import <sys/stat.h>
#import <sys/un.h>
#import <string.h>
#import <unistd.h>

static const NSUInteger MFLControlMaxLineBytes = 64 * 1024;

static NSData *MFLEncodeMessage(NSDictionary *message) {
    NSError *error = nil;
    NSData *json = [NSJSONSerialization dataWithJSONObject:message
                                                   options:0
                                                     error:&error];
    if (json == nil || error != nil) {
        return nil;
    }
    NSMutableData *line = [json mutableCopy];
    [line appendBytes:"\n" length:1];
    return line;
}

static void MFLSetNonBlocking(int fd) {
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0) {
        (void)fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    }
    int one = 1;
    (void)setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
}

static int MFLConnectUnix(const char *path) {
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    struct sockaddr_un address;
    memset(&address, 0, sizeof(address));
    address.sun_family = AF_UNIX;
    if (strlen(path) >= sizeof(address.sun_path)) {
        close(fd);
        return -1;
    }
    strlcpy(address.sun_path, path, sizeof(address.sun_path));
    if (connect(fd, (struct sockaddr *)&address, sizeof(address)) != 0) {
        int saved = errno;
        close(fd);
        errno = saved;
        return -1;
    }
    MFLSetNonBlocking(fd);
    return fd;
}

static int MFLListenUnix(const char *path) {
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    unlink(path);
    struct sockaddr_un address;
    memset(&address, 0, sizeof(address));
    address.sun_family = AF_UNIX;
    if (strlen(path) >= sizeof(address.sun_path)) {
        close(fd);
        return -1;
    }
    strlcpy(address.sun_path, path, sizeof(address.sun_path));
    if (bind(fd, (struct sockaddr *)&address, sizeof(address)) != 0) {
        int saved = errno;
        close(fd);
        errno = saved;
        return -1;
    }
    (void)chmod(path, 0600);
    if (listen(fd, 8) != 0) {
        int saved = errno;
        close(fd);
        errno = saved;
        return -1;
    }
    MFLSetNonBlocking(fd);
    return fd;
}

static BOOL MFLWriteAll(int fd, NSData *data) {
    const uint8_t *bytes = data.bytes;
    NSUInteger remaining = data.length;
    int retries = 0;
    while (remaining > 0) {
        ssize_t written = send(fd, bytes, remaining, 0);
        if (written > 0) {
            bytes += written;
            remaining -= (NSUInteger)written;
            retries = 0;
            continue;
        }
        if (written < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) &&
            retries++ < 20) {
            (void)usleep(1000);
            continue;
        }
        return NO;
    }
    return YES;
}

@interface MFLControlServer () {
    NSString *_path;
    int _listenFD;
    int _clientFD;
    dispatch_queue_t _queue;
    dispatch_source_t _acceptSource;
    dispatch_source_t _readSource;
    NSMutableData *_buffer;
}
@end

@implementation MFLControlServer

- (instancetype)initWithPath:(NSString *)path {
    self = [super init];
    if (self) {
        _path = [path copy];
        _listenFD = -1;
        _clientFD = -1;
        _queue = dispatch_queue_create("io.playcover.MetalFrameLimiter.control-server",
                                       DISPATCH_QUEUE_SERIAL);
        _buffer = [NSMutableData data];
    }
    return self;
}

- (BOOL)start {
    if (_listenFD >= 0) return YES;
    _listenFD = MFLListenUnix(_path.fileSystemRepresentation);
    if (_listenFD < 0) return NO;

    _acceptSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ,
                                           (uintptr_t)_listenFD, 0, _queue);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(_acceptSource, ^{
        [weakSelf acceptClient];
    });
    dispatch_resume(_acceptSource);
    return YES;
}

- (void)acceptClient {
    int fd = accept(_listenFD, NULL, NULL);
    if (fd < 0) return;
    if (_clientFD >= 0) {
        if (_readSource) {
            dispatch_source_cancel(_readSource);
            _readSource = nil;
        }
        close(_clientFD);
        _clientFD = -1;
        if (self.connectionHandler) self.connectionHandler(NO);
    }
    MFLSetNonBlocking(fd);
    _clientFD = fd;
    [_buffer setLength:0];
    _readSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ,
                                         (uintptr_t)fd, 0, _queue);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(_readSource, ^{
        [weakSelf readClient];
    });
    dispatch_source_set_cancel_handler(_readSource, ^{
        close(fd);
    });
    dispatch_resume(_readSource);
    [self send:@{@"t": @"hello", @"v": @1, @"role": @"plugin"}];
    if (self.connectionHandler) self.connectionHandler(YES);
}

- (void)readClient {
    uint8_t bytes[4096];
    for (;;) {
        ssize_t count = recv(_clientFD, bytes, sizeof(bytes), 0);
        if (count > 0) {
            [_buffer appendBytes:bytes length:(NSUInteger)count];
            if (_buffer.length > MFLControlMaxLineBytes) {
                [self dropClient];
                return;
            }
            [self drainLines];
            continue;
        }
        if (count == 0) {
            [self dropClient];
            return;
        }
        if (errno == EAGAIN || errno == EWOULDBLOCK) return;
        [self dropClient];
        return;
    }
}

- (void)drainLines {
    for (;;) {
        NSRange newline = [_buffer rangeOfData:[NSData dataWithBytes:"\n" length:1]
                                       options:0
                                         range:NSMakeRange(0, _buffer.length)];
        if (newline.location == NSNotFound) return;
        NSData *line = [_buffer subdataWithRange:NSMakeRange(0, newline.location)];
        [_buffer replaceBytesInRange:NSMakeRange(0, newline.location + 1)
                          withBytes:NULL
                             length:0];
        if (line.length == 0) continue;
        id object = [NSJSONSerialization JSONObjectWithData:line options:0 error:NULL];
        if ([object isKindOfClass:[NSDictionary class]] && self.messageHandler) {
            self.messageHandler((NSDictionary *)object);
        }
    }
}

- (void)dropClient {
    if (_readSource) {
        dispatch_source_cancel(_readSource);
        _readSource = nil;
    }
    _clientFD = -1;
    [_buffer setLength:0];
    if (self.connectionHandler) self.connectionHandler(NO);
}

- (void)send:(NSDictionary *)message {
    NSData *data = MFLEncodeMessage(message);
    if (data == nil) return;
    dispatch_async(_queue, ^{
        if (self->_clientFD < 0) return;
        if (!MFLWriteAll(self->_clientFD, data)) {
            [self dropClient];
        }
    });
}

- (BOOL)hasClient {
    return _clientFD >= 0;
}

- (void)stop {
    if (_readSource) {
        dispatch_source_cancel(_readSource);
        _readSource = nil;
    }
    if (_acceptSource) {
        dispatch_source_cancel(_acceptSource);
        _acceptSource = nil;
    }
    if (_listenFD >= 0) {
        close(_listenFD);
        _listenFD = -1;
    }
    unlink(_path.fileSystemRepresentation);
}

@end

@interface MFLControlClient () {
    NSString *_path;
    int _fd;
    dispatch_queue_t _queue;
    dispatch_source_t _readSource;
    dispatch_source_t _retrySource;
    NSMutableData *_buffer;
    BOOL _started;
    BOOL _stopped;
}
@end

@implementation MFLControlClient

- (instancetype)initWithPath:(NSString *)path {
    self = [super init];
    if (self) {
        _path = [path copy];
        _fd = -1;
        _queue = dispatch_queue_create("io.playcover.MetalFrameLimiter.control-client",
                                       DISPATCH_QUEUE_SERIAL);
        _buffer = [NSMutableData data];
    }
    return self;
}

- (void)start {
    dispatch_async(_queue, ^{
        if (self->_started) return;
        self->_started = YES;
        self->_stopped = NO;
        [self connectNow];
    });
}

- (void)connectNow {
    if (_stopped) return;
    if (_fd >= 0) return;
    _fd = MFLConnectUnix(_path.fileSystemRepresentation);
    if (_fd < 0) {
        [self scheduleRetry];
        return;
    }
    [_buffer setLength:0];
    _readSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ,
                                         (uintptr_t)_fd, 0, _queue);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(_readSource, ^{
        [weakSelf readServer];
    });
    dispatch_source_set_cancel_handler(_readSource, ^{
        close(self->_fd);
    });
    dispatch_resume(_readSource);
    [self send:@{@"t": @"hello", @"v": @1, @"role": @"client"}];
    if (self.connectionHandler) self.connectionHandler(YES);
}

- (void)scheduleRetry {
    if (_stopped) return;
    if (_retrySource) return;
    _retrySource = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,
                                          0, 0, _queue);
    dispatch_source_set_timer(_retrySource,
                              dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC),
                              500 * NSEC_PER_MSEC,
                              100 * NSEC_PER_MSEC);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(_retrySource, ^{
        [weakSelf connectNow];
    });
    dispatch_resume(_retrySource);
}

- (void)readServer {
    uint8_t bytes[4096];
    for (;;) {
        ssize_t count = recv(_fd, bytes, sizeof(bytes), 0);
        if (count > 0) {
            [_buffer appendBytes:bytes length:(NSUInteger)count];
            if (_buffer.length > MFLControlMaxLineBytes) {
                [self disconnect];
                return;
            }
            [self drainLines];
            continue;
        }
        if (count == 0) {
            [self disconnect];
            return;
        }
        if (errno == EAGAIN || errno == EWOULDBLOCK) return;
        [self disconnect];
        return;
    }
}

- (void)drainLines {
    for (;;) {
        NSRange newline = [_buffer rangeOfData:[NSData dataWithBytes:"\n" length:1]
                                       options:0
                                         range:NSMakeRange(0, _buffer.length)];
        if (newline.location == NSNotFound) return;
        NSData *line = [_buffer subdataWithRange:NSMakeRange(0, newline.location)];
        [_buffer replaceBytesInRange:NSMakeRange(0, newline.location + 1)
                          withBytes:NULL
                             length:0];
        if (line.length == 0) continue;
        id object = [NSJSONSerialization JSONObjectWithData:line options:0 error:NULL];
        if ([object isKindOfClass:[NSDictionary class]] && self.messageHandler) {
            self.messageHandler((NSDictionary *)object);
        }
    }
}

- (void)disconnect {
    if (_readSource) {
        dispatch_source_cancel(_readSource);
        _readSource = nil;
    }
    _fd = -1;
    [_buffer setLength:0];
    if (self.connectionHandler) self.connectionHandler(NO);
    [self scheduleRetry];
}

- (BOOL)send:(NSDictionary *)message {
    NSData *data = MFLEncodeMessage(message);
    if (data == nil) return NO;
    dispatch_async(_queue, ^{
        if (self->_fd < 0) return;
        MFLWriteAll(self->_fd, data);
    });
    return YES;
}

- (BOOL)isConnected {
    return _fd >= 0;
}

- (void)stop {
    dispatch_async(_queue, ^{
        self->_stopped = YES;
        if (self->_retrySource) {
            dispatch_source_cancel(self->_retrySource);
            self->_retrySource = nil;
        }
        [self disconnect];
    });
}

@end
