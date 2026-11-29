// Now-playing helper for NotSoUselessNotch.
//
// Since macOS 15.4 only Apple-signed processes may read the system's Now Playing information
// (MediaRemote). This library is loaded into /usr/bin/perl, which is Apple-signed, by a
// four-line perl script the app runs (see MediaRemoteSource.swift). It does exactly two things:
//
//   * writes the current Now Playing state to stdout as one JSON object per line, whenever it
//     changes (and every few seconds as a safety net);
//   * reads commands from stdin, one per line: play, pause, toggle, next, previous, seek <sec>, get.
//
// It exits when stdin closes, i.e. when the app quits or dies.

#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <stdio.h>
#include <math.h>

typedef void (*GetInfoFn)(dispatch_queue_t, void (^)(NSDictionary *));
typedef void (*GetIsPlayingFn)(dispatch_queue_t, void (^)(Boolean));
typedef void (*GetClientFn)(dispatch_queue_t, void (^)(id));
typedef NSString *(*ClientStringFn)(id);
typedef void (*RegisterFn)(dispatch_queue_t);
typedef Boolean (*SendCommandFn)(int, NSDictionary *);
typedef void (*SetElapsedFn)(double);

static GetInfoFn getInfo;
static GetIsPlayingFn getIsPlaying;
static GetClientFn getClient;
static ClientStringFn clientBundleID;
static ClientStringFn clientParentBundleID;
static RegisterFn registerForNotifications;
static SendCommandFn sendCommand;
static SetElapsedFn setElapsed;

static dispatch_queue_t queue;
static NSData *lastArtwork;
static BOOL emitPending;

static void writeLine(NSDictionary *object) {
    // dataWithJSONObject throws (and aborts the process) on anything JSON can't hold.
    if (![NSJSONSerialization isValidJSONObject:object]) return;
    NSData *json = [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
    if (!json) return;
    fwrite(json.bytes, 1, json.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

static id orNull(id value) { return value ?: [NSNull null]; }

/// Numbers only, and finite: some players report NaN or infinity (live streams, unknown length).
static id number(id value) {
    if (![value isKindOfClass:NSNumber.class]) return [NSNull null];
    double d = [value doubleValue];
    return isfinite(d) ? value : [NSNull null];
}

/// Strings only (a player could put anything in these fields).
static id string(id value) {
    return [value isKindOfClass:NSString.class] ? value : [NSNull null];
}

static void emitNow(void) {
    getInfo(queue, ^(NSDictionary *info) {
        getIsPlaying(queue, ^(Boolean playing) {
            getClient(queue, ^(id client) {
                NSString *title = info[@"kMRMediaRemoteNowPlayingInfoTitle"];
                if (![title isKindOfClass:NSString.class] || title.length == 0) {
                    lastArtwork = nil;
                    writeLine(@{ @"type": @"state", @"empty": @YES });
                    return;
                }
                NSMutableDictionary *out = [@{
                    @"type": @"state",
                    @"empty": @NO,
                    @"playing": @(playing),
                    @"bundle": orNull(client ? clientBundleID(client) : nil),
                    @"parent": orNull(client && clientParentBundleID ? clientParentBundleID(client) : nil),
                    @"title": title,
                    @"artist": string(info[@"kMRMediaRemoteNowPlayingInfoArtist"]),
                    @"album": string(info[@"kMRMediaRemoteNowPlayingInfoAlbum"]),
                    @"duration": number(info[@"kMRMediaRemoteNowPlayingInfoDuration"]),
                    @"elapsed": number(info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"]),
                    @"rate": number(info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"]),
                    @"id": string(info[@"kMRMediaRemoteNowPlayingInfoContentItemIdentifier"]),
                } mutableCopy];
                NSDate *timestamp = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
                if ([timestamp isKindOfClass:NSDate.class] && isfinite(timestamp.timeIntervalSince1970)) out[@"timestamp"] = @(timestamp.timeIntervalSince1970);

                // Artwork only when it changes (it's large): "" means "no artwork".
                NSData *art = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
                if (![art isKindOfClass:NSData.class]) art = nil;
                if (art != lastArtwork && ![art isEqualToData:lastArtwork]) {
                    lastArtwork = art;
                    out[@"artwork"] = art ? [art base64EncodedStringWithOptions:0] : @"";
                }
                writeLine(out);
            });
        });
    });
}

/// Notifications come in bursts; answer once per burst.
static void scheduleEmit(void) {
    dispatch_async(queue, ^{
        if (emitPending) return;
        emitPending = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC), queue, ^{
            emitPending = NO;
            emitNow();
        });
    });
}

static void handleCommand(NSString *line) {
    NSArray<NSString *> *parts = [line componentsSeparatedByString:@" "];
    NSString *name = parts.firstObject;
    // MediaRemote command ids: 0 play, 1 pause, 2 toggle, 4 next track, 5 previous track.
    if ([name isEqualToString:@"play"]) sendCommand(0, nil);
    else if ([name isEqualToString:@"pause"]) sendCommand(1, nil);
    else if ([name isEqualToString:@"toggle"]) sendCommand(2, nil);
    else if ([name isEqualToString:@"next"]) sendCommand(4, nil);
    else if ([name isEqualToString:@"previous"]) sendCommand(5, nil);
    else if ([name isEqualToString:@"seek"] && parts.count > 1) setElapsed(MAX(parts[1].doubleValue, 0));
    scheduleEmit();
}

static BOOL load(void) {
    void *mr = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    if (!mr) return NO;
    getInfo = dlsym(mr, "MRMediaRemoteGetNowPlayingInfo");
    getIsPlaying = dlsym(mr, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    getClient = dlsym(mr, "MRMediaRemoteGetNowPlayingClient");
    clientBundleID = dlsym(mr, "MRNowPlayingClientGetBundleIdentifier");
    clientParentBundleID = dlsym(mr, "MRNowPlayingClientGetParentAppBundleIdentifier");
    registerForNotifications = dlsym(mr, "MRMediaRemoteRegisterForNowPlayingNotifications");
    sendCommand = dlsym(mr, "MRMediaRemoteSendCommand");
    setElapsed = dlsym(mr, "MRMediaRemoteSetElapsedTime");
    return getInfo && getIsPlaying && getClient && clientBundleID && registerForNotifications
        && sendCommand && setElapsed;
}

/// Entry point, installed as a perl sub. Never returns.
void nsn_run(void *perl, void *cv) {
    @autoreleasepool {
        if (!load()) {
            writeLine(@{ @"type": @"unavailable" });
            exit(1);
        }
        queue = dispatch_queue_create("nsn.mediaremote", DISPATCH_QUEUE_SERIAL);
        registerForNotifications(queue);
        for (NSString *name in @[ @"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                                  @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
                                  @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
                                  @"kMRMediaRemoteNowPlayingApplicationClientStateDidChange" ]) {
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil
                                                        usingBlock:^(NSNotification *n) { scheduleEmit(); }];
        }

        // Safety net for apps that forget to post changes.
        dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
        dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC, 100 * NSEC_PER_MSEC);
        dispatch_source_set_event_handler(timer, ^{ emitNow(); });
        dispatch_resume(timer);

        writeLine(@{ @"type": @"ready" });

        // Commands on stdin; EOF means the app is gone.
        [NSThread detachNewThreadWithBlock:^{
            char buffer[256];
            while (fgets(buffer, sizeof buffer, stdin)) {
                NSString *line = [[NSString stringWithUTF8String:buffer]
                                  stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (line.length) dispatch_async(queue, ^{ handleCommand(line); });
            }
            exit(0);
        }];
    }
    CFRunLoopRun();
    exit(0);
}
