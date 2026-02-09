#import <UIKit/UIKit.h>
#import <Security/Security.h>
#include <sys/sysctl.h>
#include <sys/utsname.h>
#include <errno.h>
#include <string.h>

static NSString *const kAppGroupId = @"group.com.facebook.Facebook";
static NSString *const kExportFile = @"Library/Caches/SonFB/cookies.json";
static NSString *const kRestoreFile = @"Library/Caches/SonFB/restore_cookies.json";
static NSString *const kTokenExportFile = @"Library/Caches/SonFB/token.json";
static NSString *const kTokenRestoreFile = @"Library/Caches/SonFB/restore_token.json";
static NSString *const kAccessGroup = @"T84QZS65DQ.platformFamily";
static NSString *const kLogFile = @"Library/Caches/SonFB/sonfb.log";
static NSString *const kMarkerFile = @"Library/Caches/SonFB/sonfb_loaded.txt";
static NSString *const kFallbackLog = @"/var/mobile/Library/Caches/SonFB/sonfb.log";
static NSString *const kTmpLog = @"/var/tmp/sonfb.log";
static NSString *const kTmpSandboxLog = @"sonfb.log";
static NSString *const kPrefsPath = @"/var/mobile/Library/Preferences/com.khumlong.sonfb.plist";
static NSString *const kDefaultDeviceName = @"iPhone 14 Pro Max";
static NSString *const kDefaultMachine = @"iPhone15,3";
static NSString *const kItunesLookupURL = @"https://itunes.apple.com/lookup?id=284882215";
static NSString *const kPrefsFBVersionAuto = @"SpoofFBVersionAuto";
static NSString *const kPrefsFBVersion = @"SpoofFBVersion";
static NSString *const kPrefsFBBuild = @"SpoofFBBuild";
static NSString *const kPrefsFBAppVersion = @"SpoofFBAppVersion";
static NSString *const kPrefsFBLastCheck = @"SpoofFBVersionLastCheck";
static NSString *const kPrefsVerboseLogs = @"VerboseLogs";

static BOOL gPrefsLoaded = NO;
static BOOL gTweakEnabled = NO;
static BOOL gSpoofDeviceEnabled = NO;
static NSString *gSpoofDeviceName = nil;
static NSString *gSpoofMachine = nil;
static NSString *gSpoofSystemVersion = nil;
static BOOL gSpoofFBVersionAuto = YES;
static NSString *gSpoofFBVersion = nil;
static NSString *gSpoofFBBuild = nil;
static NSString *gSpoofFBAppVersion = nil;
static NSTimeInterval gSpoofFBLastCheck = 0;
static BOOL gLogReady = NO;
static BOOL gVerboseLogs = NO;
static BOOL gFBVersionFetchInFlight = NO;

static void appendLog(NSString *message);
static void appendVerboseLog(NSString *message);

static BOOL isTweakEnabled(void) {
    if (!gPrefsLoaded) {
        NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:kPrefsPath];
        if ([prefs isKindOfClass:[NSDictionary class]]) {
            NSNumber *enabled = prefs[@"TweakEnabled"];
            if ([enabled isKindOfClass:[NSNumber class]]) {
                gTweakEnabled = enabled.boolValue;
            }
        }
        gPrefsLoaded = YES;
    }
    return gTweakEnabled;
}

static void loadPrefs(void) {
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:kPrefsPath];
    gTweakEnabled = NO;
    gSpoofDeviceEnabled = NO;
    gSpoofDeviceName = kDefaultDeviceName;
    gSpoofMachine = kDefaultMachine;
    gSpoofSystemVersion = nil;
    gSpoofFBVersionAuto = YES;
    gSpoofFBVersion = nil;
    gSpoofFBBuild = nil;
    gSpoofFBAppVersion = nil;
    gSpoofFBLastCheck = 0;
    gVerboseLogs = NO;

    if (![prefs isKindOfClass:[NSDictionary class]]) {
        gPrefsLoaded = YES;
        return;
    }

    NSNumber *enabled = prefs[@"TweakEnabled"];
    if ([enabled isKindOfClass:[NSNumber class]]) {
        gTweakEnabled = enabled.boolValue;
    }

    BOOL spoofEnabled = YES;
    NSNumber *spoofFlag = prefs[@"SpoofDeviceEnabled"];
    if ([spoofFlag isKindOfClass:[NSNumber class]]) {
        spoofEnabled = spoofFlag.boolValue;
    }
    gSpoofDeviceEnabled = gTweakEnabled && spoofEnabled;

    NSString *deviceName = prefs[@"SpoofDeviceName"];
    if ([deviceName isKindOfClass:[NSString class]] && deviceName.length) {
        gSpoofDeviceName = deviceName;
    }

    NSString *machine = prefs[@"SpoofMachine"];
    if ([machine isKindOfClass:[NSString class]] && machine.length) {
        gSpoofMachine = machine;
    }

    NSString *systemVersion = prefs[@"SpoofSystemVersion"];
    if ([systemVersion isKindOfClass:[NSString class]] && systemVersion.length) {
        gSpoofSystemVersion = systemVersion;
    }

    NSNumber *fbAuto = prefs[kPrefsFBVersionAuto];
    if ([fbAuto isKindOfClass:[NSNumber class]]) {
        gSpoofFBVersionAuto = fbAuto.boolValue;
    }

    NSString *fbVersion = prefs[kPrefsFBVersion];
    if ([fbVersion isKindOfClass:[NSString class]] && fbVersion.length) {
        gSpoofFBVersion = fbVersion;
    }

    NSString *fbBuild = prefs[kPrefsFBBuild];
    if ([fbBuild isKindOfClass:[NSString class]] && fbBuild.length) {
        gSpoofFBBuild = fbBuild;
    }

    NSString *fbAppVersion = prefs[kPrefsFBAppVersion];
    if ([fbAppVersion isKindOfClass:[NSString class]] && fbAppVersion.length) {
        gSpoofFBAppVersion = fbAppVersion;
    }

    id lastCheckValue = prefs[kPrefsFBLastCheck];
    if ([lastCheckValue isKindOfClass:[NSNumber class]]) {
        gSpoofFBLastCheck = [lastCheckValue doubleValue];
    } else if ([lastCheckValue isKindOfClass:[NSString class]]) {
        gSpoofFBLastCheck = [lastCheckValue doubleValue];
    }

    NSNumber *verbose = prefs[kPrefsVerboseLogs];
    if ([verbose isKindOfClass:[NSNumber class]]) {
        gVerboseLogs = verbose.boolValue;
    }

    gPrefsLoaded = YES;
}

static BOOL shouldSpoofDevice(void) {
    if (!gPrefsLoaded) {
        return NO;
    }
    return gSpoofDeviceEnabled;
}

static BOOL shouldSpoofFBVersion(void) {
    if (!gPrefsLoaded) {
        return NO;
    }
    if (!gTweakEnabled || !gSpoofFBVersionAuto) {
        return NO;
    }
    return gSpoofFBVersion.length > 0;
}

static void persistFBLastCheck(NSTimeInterval timestamp) {
    NSMutableDictionary *prefs = [[NSDictionary dictionaryWithContentsOfFile:kPrefsPath] mutableCopy];
    if (![prefs isKindOfClass:[NSMutableDictionary class]]) {
        prefs = [NSMutableDictionary dictionary];
    }
    prefs[kPrefsFBLastCheck] = @(timestamp);
    [prefs writeToFile:kPrefsPath atomically:YES];
    gSpoofFBLastCheck = timestamp;
}

static void updateSpoofFBVersion(NSString *version, NSTimeInterval timestamp) {
    if (!version.length) {
        return;
    }
    NSMutableDictionary *prefs = [[NSDictionary dictionaryWithContentsOfFile:kPrefsPath] mutableCopy];
    if (![prefs isKindOfClass:[NSMutableDictionary class]]) {
        prefs = [NSMutableDictionary dictionary];
    }
    prefs[kPrefsFBVersionAuto] = @YES;
    prefs[kPrefsFBVersion] = version;
    prefs[kPrefsFBBuild] = version;
    prefs[kPrefsFBAppVersion] = version;
    prefs[kPrefsFBLastCheck] = @(timestamp);
    if (![prefs writeToFile:kPrefsPath atomically:YES]) {
        return;
    }
    gSpoofFBVersionAuto = YES;
    gSpoofFBVersion = version;
    gSpoofFBBuild = version;
    gSpoofFBAppVersion = version;
    gSpoofFBLastCheck = timestamp;
    appendLog([NSString stringWithFormat:@"Updated spoof FB version: %@", version]);
}

static void refreshLatestFBVersionIfNeeded(void) {
    if (!gPrefsLoaded || !gTweakEnabled || !gSpoofFBVersionAuto) {
        return;
    }
    if (gFBVersionFetchInFlight) {
        appendVerboseLog(@"FB version fetch skipped (in-flight)");
        return;
    }
    gFBVersionFetchInFlight = YES;
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    persistFBLastCheck(now);
    NSURL *url = [NSURL URLWithString:kItunesLookupURL];
    if (!url) {
        gFBVersionFetchInFlight = NO;
        return;
    }
    appendVerboseLog(@"Fetching latest FB version from iTunes");
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithURL:url
                                                             completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        gFBVersionFetchInFlight = NO;
        if (error || !data.length) {
            appendLog([NSString stringWithFormat:@"FB version fetch failed: %@", error.localizedDescription ?: @"no data"]);
            return;
        }
        if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
            NSInteger status = ((NSHTTPURLResponse *)response).statusCode;
            appendVerboseLog([NSString stringWithFormat:@"FB version response status: %ld", (long)status]);
        }
        NSDictionary *payload = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![payload isKindOfClass:[NSDictionary class]]) {
            appendVerboseLog(@"FB version fetch invalid payload");
            return;
        }
        NSArray *results = payload[@"results"];
        if (![results isKindOfClass:[NSArray class]] || results.count == 0) {
            appendVerboseLog(@"FB version fetch empty results");
            return;
        }
        NSDictionary *entry = results.firstObject;
        NSString *version = entry[@"version"];
        if (![version isKindOfClass:[NSString class]] || !version.length) {
            appendVerboseLog(@"FB version fetch missing version");
            return;
        }
        updateSpoofFBVersion(version, now);
    }];
    [task resume];
}

static NSURL *appGroupURL(void) {
    NSURL *url = [[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:kAppGroupId];
    if (!url) {
        return nil;
    }
    NSURL *dir = [url URLByAppendingPathComponent:@"Library/Caches/SonFB" isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return url;
}

static NSURL *cacheDirURL(void) {
    NSString *home = NSHomeDirectory();
    if (!home.length) {
        return nil;
    }
    NSString *path = [home stringByAppendingPathComponent:@"Library/Caches/SonFB"];
    [[NSFileManager defaultManager] createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
    return [NSURL fileURLWithPath:path isDirectory:YES];
}

static void writeData(NSURL *dirURL, NSString *relativePath, NSData *data) __attribute__((unused));
static void writeData(NSURL *dirURL, NSString *relativePath, NSData *data) {
    if (!dirURL || !relativePath.length || !data) {
        return;
    }
    NSURL *fileURL = [dirURL URLByAppendingPathComponent:relativePath];
    [data writeToURL:fileURL atomically:YES];
}

static NSData *readData(NSURL *dirURL, NSString *relativePath) __attribute__((unused));
static NSData *readData(NSURL *dirURL, NSString *relativePath) {
    if (!dirURL || !relativePath.length) {
        return nil;
    }
    NSURL *fileURL = [dirURL URLByAppendingPathComponent:relativePath];
    return [NSData dataWithContentsOfURL:fileURL];
}

static void appendLog(NSString *message) {
    if (!gLogReady) {
        return;
    }
    NSURL *group = appGroupURL();
    if (!message.length) {
        return;
    }
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [NSDate date], message];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) {
        return;
    }
    if (group) {
        NSURL *fileURL = [group URLByAppendingPathComponent:kLogFile];
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:fileURL.path];
        if (!handle) {
            [data writeToURL:fileURL atomically:YES];
        } else {
            [handle seekToEndOfFile];
            [handle writeData:data];
            [handle closeFile];
        }
    }
    NSLog(@"[SonFB] %@", message);

    NSString *fallbackDir = [kFallbackLog stringByDeletingLastPathComponent];
    [[NSFileManager defaultManager] createDirectoryAtPath:fallbackDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSFileHandle *fallback = [NSFileHandle fileHandleForWritingAtPath:kFallbackLog];
    if (!fallback) {
        [data writeToFile:kFallbackLog atomically:YES];
    } else {
        [fallback seekToEndOfFile];
        [fallback writeData:data];
        [fallback closeFile];
    }

    NSURL *cacheDir = cacheDirURL();
    if (cacheDir) {
        NSURL *cacheLog = [cacheDir URLByAppendingPathComponent:@"sonfb.log"];
        NSFileHandle *cacheHandle = [NSFileHandle fileHandleForWritingAtPath:cacheLog.path];
        if (!cacheHandle) {
            [data writeToURL:cacheLog atomically:YES];
        } else {
            [cacheHandle seekToEndOfFile];
            [cacheHandle writeData:data];
            [cacheHandle closeFile];
        }
    }

    NSFileHandle *tmpHandle = [NSFileHandle fileHandleForWritingAtPath:kTmpLog];
    if (!tmpHandle) {
        [data writeToFile:kTmpLog atomically:YES];
    } else {
        [tmpHandle seekToEndOfFile];
        [tmpHandle writeData:data];
        [tmpHandle closeFile];
    }

    NSString *tmpDir = NSTemporaryDirectory();
    if (tmpDir.length) {
        NSString *tmpPath = [tmpDir stringByAppendingPathComponent:kTmpSandboxLog];
        NSFileHandle *sandboxHandle = [NSFileHandle fileHandleForWritingAtPath:tmpPath];
        if (!sandboxHandle) {
            [data writeToFile:tmpPath atomically:YES];
        } else {
            [sandboxHandle seekToEndOfFile];
            [sandboxHandle writeData:data];
            [sandboxHandle closeFile];
        }
    }
}

static void appendVerboseLog(NSString *message) {
    if (!gVerboseLogs) {
        return;
    }
    appendLog(message);
}

static void touchMarkerFile(void) {
    if (!gLogReady) {
        return;
    }
    NSString *stamp = [NSString stringWithFormat:@"Loaded %@\n", [NSDate date]];
    NSData *data = [stamp dataUsingEncoding:NSUTF8StringEncoding];
    NSURL *group = appGroupURL();
    if (group && data) {
        NSURL *fileURL = [group URLByAppendingPathComponent:kMarkerFile];
        [data writeToURL:fileURL atomically:YES];
    }
    NSURL *cacheDir = cacheDirURL();
    if (cacheDir && data) {
        NSURL *fileURL = [cacheDir URLByAppendingPathComponent:@"sonfb_loaded.txt"];
        [data writeToURL:fileURL atomically:YES];
    }
}

#if 0
static BOOL isFacebookDomain(NSString *domain) {
    if (!domain.length) {
        return NO;
    }
    NSString *d = domain.lowercaseString;
    return ([d containsString:@"facebook.com"] ||
            [d containsString:@"fb.com"] ||
            [d containsString:@"fb.me"] ||
            [d containsString:@"fbcdn.net"]);
}

static BOOL isFacebookService(NSString *service) {
    if (!service.length) {
        return NO;
    }
    NSString *s = service.lowercaseString;
    return ([s containsString:@"facebook"] || [s containsString:@"com.facebook"]);
}

static NSDictionary *serializeKeychainItem(NSDictionary *item, NSString *secClass) {
    if (![item isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSString *service = item[(__bridge id)kSecAttrService];
    if (!isFacebookService(service)) {
        return nil;
    }
    NSMutableDictionary *entry = [NSMutableDictionary dictionary];
    entry[@"class"] = secClass ?: @"";
    entry[@"service"] = service ?: @"";
    entry[@"account"] = item[(__bridge id)kSecAttrAccount] ?: @"";
    entry[@"access_group"] = item[(__bridge id)kSecAttrAccessGroup] ?: @"";
    entry[@"label"] = item[(__bridge id)kSecAttrLabel] ?: @"";
    NSData *generic = item[(__bridge id)kSecAttrGeneric];
    if ([generic isKindOfClass:[NSData class]]) {
        entry[@"generic"] = [generic base64EncodedStringWithOptions:0];
    }
    if (item[(__bridge id)kSecAttrServer]) entry[@"server"] = item[(__bridge id)kSecAttrServer];
    if (item[(__bridge id)kSecAttrPath]) entry[@"path"] = item[(__bridge id)kSecAttrPath];
    if (item[(__bridge id)kSecAttrPort]) entry[@"port"] = item[(__bridge id)kSecAttrPort];
    if (item[(__bridge id)kSecAttrProtocol]) entry[@"protocol"] = item[(__bridge id)kSecAttrProtocol];
    if (item[(__bridge id)kSecAttrAuthenticationType]) entry[@"auth_type"] = item[(__bridge id)kSecAttrAuthenticationType];
    NSData *data = item[(__bridge id)kSecValueData];
    if ([data isKindOfClass:[NSData class]]) {
        entry[@"data"] = [data base64EncodedStringWithOptions:0];
    }
    return entry;
}

static NSArray<NSDictionary *> *exportKeychainItems(void) {
    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    NSArray *classes = @[ (__bridge id)kSecClassGenericPassword, (__bridge id)kSecClassInternetPassword ];
    for (id secClass in classes) {
        NSMutableDictionary *query = [NSMutableDictionary dictionary];
        query[(__bridge id)kSecClass] = secClass;
        query[(__bridge id)kSecAttrAccessGroup] = kAccessGroup;
        query[(__bridge id)kSecReturnAttributes] = @YES;
        query[(__bridge id)kSecReturnData] = @YES;
        query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitAll;

        CFTypeRef result = NULL;
        OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
        if (status != errSecSuccess || !result) {
            if (result) {
                CFRelease(result);
            }
            continue;
        }
        NSArray *list = CFBridgingRelease(result);
        for (NSDictionary *item in list) {
            NSString *classString = [(NSString *)secClass copy];
            NSDictionary *entry = serializeKeychainItem(item, classString);
            if (entry) {
                [items addObject:entry];
            }
        }
    }
    return items;
}

static void exportAccountInfo(void) {
	NSMutableDictionary *info = [NSMutableDictionary dictionary];
	
	// ============= 1. LẤY COOKIES từ NSHTTPCookieStorage (chạy bên trong Facebook app) =============
	@try {
		NSHTTPCookieStorage *cookieStorage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
		NSArray *allCookies = [cookieStorage cookies];
		NSMutableArray *fbCookies = [NSMutableArray array];
		NSString *userId = nil;
		
		for (NSHTTPCookie *cookie in allCookies) {
			NSString *domain = cookie.domain;
			if ([domain containsString:@"facebook.com"] || [domain containsString:@"fb.com"]) {
				[fbCookies addObject:[NSString stringWithFormat:@"%@=%@", cookie.name, cookie.value]];
				
				// Lấy user ID từ c_user cookie
				if ([cookie.name isEqualToString:@"c_user"]) {
					userId = cookie.value;
				}
			}
		}
		
		if (fbCookies.count > 0) {
			info[@"cookie"] = [fbCookies componentsJoinedByString:@"; "];
		}
		if (userId) {
			info[@"user_id"] = userId;
		}
		
		appendLog([NSString stringWithFormat:@"exportAccountInfo: Found %lu cookies, userId=%@", 
			(unsigned long)fbCookies.count, userId ?: @"(none)"]);
	} @catch (NSException *exception) {
		appendLog([NSString stringWithFormat:@"exportAccountInfo cookie error: %@", exception.reason]);
	}
	
	// ============= 2. LẤY TOKEN & PASSWORD từ Keychain =============
	NSArray<NSString *> *targetServices = @[
		@"com.facebook.graph",
		@"com.facebook.accountstatus",
		@"com.facebook.tim",
		@"com.facebook.account.zmshimmed",
		@"facebook.activeaccount",
		@"com.facebook.account",
		@"FBSession",
		@"password"  // Thử tìm password
	];
	
	for (NSString *serviceName in targetServices) {
		NSMutableDictionary *query = [NSMutableDictionary dictionary];
		query[(__bridge id)kSecClass] = (__bridge id)kSecClassGenericPassword;
		query[(__bridge id)kSecAttrService] = serviceName;
		query[(__bridge id)kSecReturnAttributes] = @YES;
		query[(__bridge id)kSecReturnData] = @YES;
		query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitAll;
		
		CFTypeRef result = NULL;
		OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
		
		if (status == errSecSuccess && result) {
			NSArray *items = CFBridgingRelease(result);
			
			for (NSDictionary *item in items) {
				NSData *valueData = item[(__bridge id)kSecValueData];
				id accountObj = item[(__bridge id)kSecAttrAccount];
				
				NSString *account = nil;
				if ([accountObj isKindOfClass:[NSString class]]) {
					account = accountObj;
				} else if ([accountObj isKindOfClass:[NSData class]]) {
					account = [[NSString alloc] initWithData:accountObj encoding:NSUTF8StringEncoding];
				}
				
				NSString *value = nil;
				if ([valueData isKindOfClass:[NSData class]] && valueData.length > 0) {
					value = [[NSString alloc] initWithData:valueData encoding:NSUTF8StringEncoding];
					if (!value) {
						value = [[NSString alloc] initWithData:valueData encoding:NSASCIIStringEncoding];
					}
				}
				
				// Tìm token
				if (value && [value hasPrefix:@"EAAA"] && value.length > 50 && !info[@"token"]) {
					info[@"token"] = value;
					appendLog([NSString stringWithFormat:@"Found token in service=%@, length=%lu", 
						serviceName, (unsigned long)value.length]);
				}
				
				// Tìm password
				if (value && !info[@"password"]) {
					if ([serviceName containsString:@"password"] || 
						[account containsString:@"password"]) {
						info[@"password"] = value;
						appendLog([NSString stringWithFormat:@"Found password in service=%@", serviceName]);
					}
				}
				
				// Lấy userId từ account nếu chưa có
				if (!info[@"user_id"] && account && account.length >= 10) {
					NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
					if ([account rangeOfCharacterFromSet:nonDigits].location == NSNotFound) {
						info[@"user_id"] = account;
					}
				}
			}
		}
	}
	
	// Lưu vào file
	NSURL *cacheDir = cacheDirURL();
	if (cacheDir) {
		NSData *data = [NSJSONSerialization dataWithJSONObject:info options:NSJSONWritingPrettyPrinted error:nil];
		if (data) {
			writeData(cacheDir, @"account_info.json", data);
			appendLog([NSString stringWithFormat:@"exportAccountInfo: Saved account info (cookie=%@, token=%@, password=%@, user_id=%@)", 
				info[@"cookie"] ? @"YES" : @"NO",
				info[@"token"] ? @"YES" : @"NO", 
				info[@"password"] ? @"YES" : @"NO",
				info[@"user_id"] ?: @"NO"]);
		}
	}
	
	NSURL *group = appGroupURL();
	if (group) {
		NSData *data = [NSJSONSerialization dataWithJSONObject:info options:NSJSONWritingPrettyPrinted error:nil];
		if (data) {
			writeData(group, @"Library/Caches/SonFB/account_info.json", data);
		}
	}
}

static void exportTokens(void) {
    NSURL *group = appGroupURL();
    NSURL *fileURL = [group URLByAppendingPathComponent:kTokenExportFile];
    NSArray<NSDictionary *> *items = exportKeychainItems();
    NSData *data = [NSJSONSerialization dataWithJSONObject:items options:NSJSONWritingPrettyPrinted error:nil];
    if (data) {
        if (group) {
            [data writeToURL:fileURL atomically:YES];
        }
        NSURL *cacheDir = cacheDirURL();
        writeData(cacheDir, @"token.json", data);
        appendLog([NSString stringWithFormat:@"exportTokens: %lu items", (unsigned long)items.count]);
    }
}

static NSDictionary *buildKeychainAdd(NSDictionary *entry) {
    NSString *secClass = entry[@"class"];
    if (!secClass.length) {
        return nil;
    }
    NSMutableDictionary *add = [NSMutableDictionary dictionary];
    add[(__bridge id)kSecClass] = secClass;
    add[(__bridge id)kSecAttrAccessGroup] = kAccessGroup;
    if (entry[@"service"]) add[(__bridge id)kSecAttrService] = entry[@"service"];
    if (entry[@"account"]) add[(__bridge id)kSecAttrAccount] = entry[@"account"];
    if (entry[@"label"]) add[(__bridge id)kSecAttrLabel] = entry[@"label"];
    if (entry[@"server"]) add[(__bridge id)kSecAttrServer] = entry[@"server"];
    if (entry[@"path"]) add[(__bridge id)kSecAttrPath] = entry[@"path"];
    if (entry[@"port"]) add[(__bridge id)kSecAttrPort] = entry[@"port"];
    if (entry[@"protocol"]) add[(__bridge id)kSecAttrProtocol] = entry[@"protocol"];
    if (entry[@"auth_type"]) add[(__bridge id)kSecAttrAuthenticationType] = entry[@"auth_type"];
    NSString *generic = entry[@"generic"];
    if ([generic isKindOfClass:[NSString class]] && generic.length) {
        NSData *data = [[NSData alloc] initWithBase64EncodedString:generic options:0];
        if (data) add[(__bridge id)kSecAttrGeneric] = data;
    }
    NSString *dataB64 = entry[@"data"];
    if ([dataB64 isKindOfClass:[NSString class]] && dataB64.length) {
        NSData *data = [[NSData alloc] initWithBase64EncodedString:dataB64 options:0];
        if (data) add[(__bridge id)kSecValueData] = data;
    }
    return add;
}

static void importTokensIfNeeded(void) {
    NSURL *group = appGroupURL();
    NSURL *restoreURL = group ? [group URLByAppendingPathComponent:kTokenRestoreFile] : nil;
    NSData *data = restoreURL ? [NSData dataWithContentsOfURL:restoreURL] : nil;
    if (!data) {
        NSURL *cacheDir = cacheDirURL();
        data = readData(cacheDir, @"restore_token.json");
        if (!data) {
            NSLog(@"[SonFB] importTokens: no restore file");
            return;
        }
    }
    if (!data) {
        return;
    }
    NSArray *items = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![items isKindOfClass:[NSArray class]]) {
        NSLog(@"[SonFB] importTokens: invalid json");
        return;
    }
    NSInteger imported = 0;
    for (NSDictionary *entry in items) {
        if (![entry isKindOfClass:[NSDictionary class]]) {
            continue;
        }
        NSDictionary *add = buildKeychainAdd(entry);
        if (!add) {
            continue;
        }
        NSMutableDictionary *del = [add mutableCopy];
        [del removeObjectForKey:(__bridge id)kSecValueData];
        SecItemDelete((__bridge CFDictionaryRef)del);
        if (SecItemAdd((__bridge CFDictionaryRef)add, NULL) == errSecSuccess) {
            imported += 1;
        }
    }
    if (restoreURL) {
        [[NSFileManager defaultManager] removeItemAtURL:restoreURL error:nil];
    }
    NSURL *cacheDir = cacheDirURL();
    if (cacheDir) {
        [[NSFileManager defaultManager] removeItemAtURL:[cacheDir URLByAppendingPathComponent:@"restore_token.json"] error:nil];
    }
    appendLog([NSString stringWithFormat:@"importTokens: %ld items", (long)imported]);
}

static NSArray<NSDictionary *> *serializeCookies(void) {
    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    NSArray<NSHTTPCookie *> *cookies = NSHTTPCookieStorage.sharedHTTPCookieStorage.cookies ?: @[];
    for (NSHTTPCookie *cookie in cookies) {
        if (!isFacebookDomain(cookie.domain)) {
            continue;
        }
        NSMutableDictionary *props = [cookie.properties mutableCopy] ?: [NSMutableDictionary dictionary];
        props[@"Name"] = cookie.name ?: @"";
        props[@"Value"] = cookie.value ?: @"";
        props[@"Domain"] = cookie.domain ?: @"";
        props[@"Path"] = cookie.path ?: @"/";
        if (cookie.expiresDate) {
            props[@"Expires"] = @([cookie.expiresDate timeIntervalSince1970]);
        }
        [items addObject:props];
    }
    return items;
}

static void exportCookies(void) {
    NSURL *group = appGroupURL();
    NSURL *fileURL = [group URLByAppendingPathComponent:kExportFile];

    NSArray<NSDictionary *> *items = serializeCookies();
    NSData *data = [NSJSONSerialization dataWithJSONObject:items options:NSJSONWritingPrettyPrinted error:nil];
    if (data) {
        if (group) {
            [data writeToURL:fileURL atomically:YES];
        }
        NSURL *cacheDir = cacheDirURL();
        writeData(cacheDir, @"cookies.json", data);
        appendLog([NSString stringWithFormat:@"exportCookies: %lu items", (unsigned long)items.count]);
    }
}

static void importCookiesIfNeeded(void) {
    NSURL *group = appGroupURL();
    NSURL *restoreURL = group ? [group URLByAppendingPathComponent:kRestoreFile] : nil;
    NSData *data = restoreURL ? [NSData dataWithContentsOfURL:restoreURL] : nil;
    if (!data) {
        NSURL *cacheDir = cacheDirURL();
        data = readData(cacheDir, @"restore_cookies.json");
        if (!data) {
            NSLog(@"[SonFB] importCookies: no restore file");
            return;
        }
    }
    if (!data) {
        return;
    }
    NSArray *items = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![items isKindOfClass:[NSArray class]]) {
        NSLog(@"[SonFB] importCookies: invalid json");
        return;
    }
    NSMutableArray *existing = [NSHTTPCookieStorage.sharedHTTPCookieStorage.cookies mutableCopy] ?: [NSMutableArray array];
    NSInteger imported = 0;
    for (NSDictionary *raw in items) {
        if (![raw isKindOfClass:[NSDictionary class]]) {
            continue;
        }
        NSMutableDictionary *props = [raw mutableCopy];
        NSNumber *expires = props[@"Expires"];
        if ([expires isKindOfClass:[NSNumber class]]) {
            props[NSHTTPCookieExpires] = [NSDate dateWithTimeIntervalSince1970:expires.doubleValue];
        }
        NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:props];
        if (cookie) {
            [NSHTTPCookieStorage.sharedHTTPCookieStorage setCookie:cookie];
            [existing addObject:cookie];
            imported += 1;
        }
    }
    if (restoreURL) {
        [[NSFileManager defaultManager] removeItemAtURL:restoreURL error:nil];
    }
    NSURL *cacheDir = cacheDirURL();
    if (cacheDir) {
        [[NSFileManager defaultManager] removeItemAtURL:[cacheDir URLByAppendingPathComponent:@"restore_cookies.json"] error:nil];
    }
    appendLog([NSString stringWithFormat:@"importCookies: %ld items", (long)imported]);
}
#endif

static void handleBecameActive(void) {
    loadPrefs();
    if (!isTweakEnabled()) {
        return;
    }
    if (!gLogReady) {
        gLogReady = YES;
        appendLog(@"tweak initialized");
        touchMarkerFile();
    }
    refreshLatestFBVersionIfNeeded();
}

static void handleWillResignActive(void) {
    loadPrefs();
    if (!isTweakEnabled()) {
        return;
    }
}

static void registerLifecycleObservers(void) {
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(__unused NSNotification *note) {
        handleBecameActive();
    }];
    [center addObserverForName:UIApplicationWillResignActiveNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(__unused NSNotification *note) {
        handleWillResignActive();
    }];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        handleBecameActive();
    });
}

%ctor {
    @try {
        NSString *bundleId = [[NSBundle mainBundle] bundleIdentifier] ?: @"(unknown)";
        if (![bundleId isEqualToString:@"com.facebook.Facebook"]) {
            return;
        }
        registerLifecycleObservers();
    } @catch (NSException *exception) {
        NSLog(@"[SonFB] tweak init exception: %@", exception.reason ?: @"unknown");
    }
}

%hook UIDevice
- (NSString *)name {
    if (shouldSpoofDevice()) {
        return gSpoofDeviceName ?: %orig;
    }
    return %orig;
}

- (NSString *)model {
    if (shouldSpoofDevice()) {
        return @"iPhone";
    }
    return %orig;
}

- (NSString *)localizedModel {
    if (shouldSpoofDevice()) {
        return @"iPhone";
    }
    return %orig;
}

- (NSString *)systemVersion {
    if (shouldSpoofDevice() && gSpoofSystemVersion.length) {
        return gSpoofSystemVersion;
    }
    return %orig;
}
%end

%hook NSBundle
- (id)objectForInfoDictionaryKey:(NSString *)key {
    if (shouldSpoofFBVersion()) {
        NSString *bundleId = self.bundleIdentifier;
        if ([bundleId isKindOfClass:[NSString class]] && [bundleId isEqualToString:@"com.facebook.Facebook"]) {
            if ([key isEqualToString:@"CFBundleShortVersionString"]) {
                return gSpoofFBVersion ?: %orig;
            }
            if ([key isEqualToString:@"CFBundleVersion"]) {
                return gSpoofFBBuild ?: gSpoofFBVersion ?: %orig;
            }
            if ([key isEqualToString:@"FBAppVersion"]) {
                return gSpoofFBAppVersion ?: gSpoofFBVersion ?: %orig;
            }
        }
    }
    return %orig;
}
%end

static int sysctlReturnString(const char *value, void *oldp, size_t *oldlenp) {
    if (!value || !oldlenp) {
        errno = EINVAL;
        return -1;
    }
    size_t valueLen = strlen(value) + 1;
    if (!oldp) {
        *oldlenp = valueLen;
        return 0;
    }
    if (*oldlenp < valueLen) {
        *oldlenp = valueLen;
        errno = ENOMEM;
        return -1;
    }
    memcpy(oldp, value, valueLen);
    *oldlenp = valueLen;
    return 0;
}

%hookf(int, sysctlbyname, const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (shouldSpoofDevice() && name && oldlenp && !newp && newlen == 0) {
        if (strcmp(name, "hw.machine") == 0) {
            const char *machine = gSpoofMachine.UTF8String;
            if (machine && machine[0]) {
                return sysctlReturnString(machine, oldp, oldlenp);
            }
        }
    }
    return %orig;
}

%hookf(int, uname, struct utsname *name) {
    int ret = %orig;
    if (ret == 0 && shouldSpoofDevice() && name) {
        const char *machine = gSpoofMachine.UTF8String;
        if (machine && machine[0]) {
            strncpy(name->machine, machine, sizeof(name->machine) - 1);
            name->machine[sizeof(name->machine) - 1] = '\0';
        }
    }
    return ret;
}
