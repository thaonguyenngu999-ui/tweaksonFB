#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <objc/message.h>
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#import <spawn.h>
#import <sys/wait.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <unistd.h>
#include <stdio.h>
#include <stdlib.h>

static NSString *const kAppBundleID = @"com.facebook.Facebook";
static NSString *const kBackupRoot = @"/var/mobile/Media/SonFBBackups";
static NSString *const kSharedAppGroupRoot = @"/var/mobile/Containers/Shared/AppGroup";
static NSString *const kPluginKitRoot = @"/var/mobile/Containers/Data/PluginKitPlugin";
static NSString *const kDataAppRoot = @"/var/mobile/Containers/Data/Application";
static NSString *const kCookieExportFile = @"Library/Caches/SonFB/cookies.json";
static NSString *const kCookieRestoreFile = @"Library/Caches/SonFB/restore_cookies.json";
static NSString *const kTokenExportFile = @"Library/Caches/SonFB/token.json";
static NSString *const kTokenRestoreFile = @"Library/Caches/SonFB/restore_token.json";
static NSString *const kPrefsPath = @"/var/mobile/Library/Preferences/com.khumlong.sonfb.plist";

static NSDictionary *wipeExtrasForFacebook(void);
static NSArray<NSDictionary *> *spoofDeviceProfiles(void);
static NSDictionary *randomizeSpoofDevicePrefs(void);
static void appendRandomSpoofToPayload(NSMutableDictionary *payload);

static NSString *runCommandAndCaptureOutput(NSArray<NSString *> *arguments, NSError **error);
static NSArray<NSString *> *facebookKeychainGroups(void);
static BOOL isFacebookKeychainItemWithGroups(NSDictionary *item, NSArray<NSString *> *groups);
static void fixOwnership(NSString *path);
static NSDictionary *findStringInContainers(NSString *needle);
static NSDictionary *findStringDeep(NSString *needle);
static NSArray<NSString *> *searchPathsForNeedle(NSArray<NSString *> *roots, NSData *needle, NSUInteger maxBytes, NSUInteger limit);
static NSString *appDataContainerPath(void);
static NSString *appGroupContainerPath(NSString *groupIdentifier);
static NSArray<NSDictionary *> *containerSpecs(void);
static NSString *findDataContainerByMarkers(void);
static BOOL containerHasFacebookMarkers(NSString *path);
static NSString *safeBackupName(NSString *name);

static id jsonSafeValue(id value);
static id decodeJsonValue(id value);
static NSString *buildInsertSQLForTable(NSString *table, NSArray<NSString *> *columns, NSString *whereClause);
static int runHttpServer(uint16_t port);

static void loadPrivateFrameworks(void) {
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		dlopen("/System/Library/PrivateFrameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_LAZY);
		dlopen("/System/Library/PrivateFrameworks/MobileContainerManager.framework/MobileContainerManager", RTLD_LAZY);
	});
}

static NSString *safeFolderNameForTypeAndIdentifier(NSString *type, NSString *identifier) {
	NSString *safe = [[identifier stringByReplacingOccurrencesOfString:@"/" withString:@"_"]
					  stringByReplacingOccurrencesOfString:@":" withString:@"_"];
	return [NSString stringWithFormat:@"%@_%@", type, safe];
}

static NSString *safeBackupName(NSString *name) {
	if (!name.length) {
		return nil;
	}
	NSString *trimmed = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if (!trimmed.length) {
		return nil;
	}
	NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_. "];
	NSMutableString *output = [NSMutableString string];
	for (NSUInteger i = 0; i < trimmed.length; i++) {
		unichar ch = [trimmed characterAtIndex:i];
		if ([allowed characterIsMember:ch]) {
			if (ch == ' ') {
				[output appendString:@"_"];
			} else {
				[output appendFormat:@"%C", ch];
			}
		}
	}
	while ([output hasPrefix:@"_"]) {
		[output deleteCharactersInRange:NSMakeRange(0, 1)];
	}
	while ([output hasSuffix:@"_"]) {
		[output deleteCharactersInRange:NSMakeRange(output.length - 1, 1)];
	}
	if (output.length > 64) {
		output = [[output substringToIndex:64] mutableCopy];
	}
	if (!output.length || [output isEqualToString:@"."] || [output isEqualToString:@".."]) {
		return nil;
	}
	return output;
}

static NSString *safeFolderNameForPath(NSString *path) {
	if (!path.length) {
		return nil;
	}
	NSString *safe = [[path stringByReplacingOccurrencesOfString:@"/" withString:@"_"]
					  stringByReplacingOccurrencesOfString:@":" withString:@"_"];
	return safe;
}

static NSArray<NSString *> *genericExtraPathsForBundle(NSString *bundleId) {
	if (!bundleId.length) {
		return @[];
	}
	return @[
		[NSString stringWithFormat:@"/var/mobile/Library/Preferences/%@.plist", bundleId],
		[NSString stringWithFormat:@"/var/mobile/Library/Preferences/%@.plist.lock", bundleId],
		[NSString stringWithFormat:@"/var/mobile/Library/Preferences/%@.plist.old", bundleId],
		[NSString stringWithFormat:@"/var/mobile/Library/Caches/%@", bundleId],
		[NSString stringWithFormat:@"/var/mobile/Library/Application Support/%@", bundleId],
		[NSString stringWithFormat:@"/var/mobile/Library/Saved Application State/%@.savedState", bundleId],
		[NSString stringWithFormat:@"/var/mobile/Library/Logs/%@", bundleId]
	];
}

static NSArray<NSString *> *extraPathsForFacebook(void) {
	NSMutableArray<NSString *> *paths = [NSMutableArray array];
	[paths addObjectsFromArray:genericExtraPathsForBundle(kAppBundleID)];
	NSOrderedSet *set = [NSOrderedSet orderedSetWithArray:paths];
	return set.array ?: @[];
}

static NSString *extraFolderNameForPath(NSString *path) {
	NSString *safe = safeFolderNameForPath(path) ?: @"";
	return [NSString stringWithFormat:@"extra_%@", safe];
}

static NSArray<NSDictionary *> *spoofDeviceProfiles(void) {
	return @[
		@{ @"name": @"iPhone X", @"machine": @"iPhone10,3" },
		@{ @"name": @"iPhone XR", @"machine": @"iPhone11,8" },
		@{ @"name": @"iPhone XS", @"machine": @"iPhone11,2" },
		@{ @"name": @"iPhone XS Max", @"machine": @"iPhone11,4" },
		@{ @"name": @"iPhone 11", @"machine": @"iPhone12,1" },
		@{ @"name": @"iPhone 11 Pro", @"machine": @"iPhone12,3" },
		@{ @"name": @"iPhone 11 Pro Max", @"machine": @"iPhone12,5" },
		@{ @"name": @"iPhone 12 mini", @"machine": @"iPhone13,1" },
		@{ @"name": @"iPhone 12", @"machine": @"iPhone13,2" },
		@{ @"name": @"iPhone 12 Pro", @"machine": @"iPhone13,3" },
		@{ @"name": @"iPhone 12 Pro Max", @"machine": @"iPhone13,4" },
		@{ @"name": @"iPhone 13 mini", @"machine": @"iPhone14,4" },
		@{ @"name": @"iPhone 13", @"machine": @"iPhone14,5" },
		@{ @"name": @"iPhone 13 Pro", @"machine": @"iPhone14,2" },
		@{ @"name": @"iPhone 13 Pro Max", @"machine": @"iPhone14,3" },
		@{ @"name": @"iPhone 14", @"machine": @"iPhone14,7" },
		@{ @"name": @"iPhone 14 Plus", @"machine": @"iPhone14,8" },
		@{ @"name": @"iPhone 14 Pro", @"machine": @"iPhone15,2" },
		@{ @"name": @"iPhone 14 Pro Max", @"machine": @"iPhone15,3" },
		@{ @"name": @"iPhone 15", @"machine": @"iPhone15,4" },
		@{ @"name": @"iPhone 15 Plus", @"machine": @"iPhone15,5" },
		@{ @"name": @"iPhone 15 Pro", @"machine": @"iPhone16,1" },
		@{ @"name": @"iPhone 15 Pro Max", @"machine": @"iPhone16,2" },
		@{ @"name": @"iPhone 16", @"machine": @"iPhone17,3" },
		@{ @"name": @"iPhone 16 Plus", @"machine": @"iPhone17,4" },
		@{ @"name": @"iPhone 16 Pro", @"machine": @"iPhone17,1" },
		@{ @"name": @"iPhone 16 Pro Max", @"machine": @"iPhone17,2" },
		@{ @"name": @"iPhone 17", @"machine": @"iPhone18,3" },
		@{ @"name": @"iPhone 17 Pro", @"machine": @"iPhone18,1" },
		@{ @"name": @"iPhone 17 Pro Max", @"machine": @"iPhone18,2" }
	];
}

static NSDictionary *randomizeSpoofDevicePrefs(void) {
	NSArray<NSDictionary *> *profiles = spoofDeviceProfiles();
	if (profiles.count == 0) {
		return nil;
	}
	uint32_t index = arc4random_uniform((uint32_t)profiles.count);
	NSDictionary *profile = profiles[index];
	NSString *name = profile[@"name"] ?: @"";
	NSString *machine = profile[@"machine"] ?: @"";
	if (!name.length || !machine.length) {
		return nil;
	}
	NSMutableDictionary *prefs = [[NSDictionary dictionaryWithContentsOfFile:kPrefsPath] mutableCopy];
	if (![prefs isKindOfClass:[NSMutableDictionary class]]) {
		prefs = [NSMutableDictionary dictionary];
	}
	prefs[@"SpoofDeviceName"] = name;
	prefs[@"SpoofMachine"] = machine;
	prefs[@"TweakEnabled"] = @YES;
	prefs[@"SpoofDeviceEnabled"] = @YES;
	prefs[@"SpoofFBVersionAuto"] = @YES;
	if (![prefs writeToFile:kPrefsPath atomically:YES]) {
		return nil;
	}
	fixOwnership(kPrefsPath);
	return @{ @"name": name, @"machine": machine };
}

static void appendRandomSpoofToPayload(NSMutableDictionary *payload) {
	if (!payload) {
		return;
	}
	NSDictionary *randomized = randomizeSpoofDevicePrefs();
	if (![randomized isKindOfClass:[NSDictionary class]]) {
		return;
	}
	NSString *name = randomized[@"name"] ?: @"";
	NSString *machine = randomized[@"machine"] ?: @"";
	if (name.length) {
		payload[@"random_device"] = name;
	}
	if (machine.length) {
		payload[@"random_machine"] = machine;
	}
}

static NSString *formatDateString(NSDate *date, NSTimeZone *tz) {
	if (!date) {
		return @"";
	}
	NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
	formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
	formatter.timeZone = tz ?: [NSTimeZone localTimeZone];
	formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss ZZZZZ";
	return [formatter stringFromDate:date] ?: @"";
}

static NSString *localizeLegacyDateString(NSString *dateString) {
	if (!dateString.length) {
		return @"";
	}
	NSDateFormatter *parser = [[NSDateFormatter alloc] init];
	parser.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
	parser.dateFormat = @"yyyy-MM-dd HH:mm:ss Z";
	NSDate *parsed = [parser dateFromString:dateString];
	if (!parsed) {
		return dateString;
	}
	return formatDateString(parsed, [NSTimeZone localTimeZone]);
}

static NSString *createdAtForMeta(NSDictionary *meta) {
	if (![meta isKindOfClass:[NSDictionary class]]) {
		return @"";
	}
	NSString *local = meta[@"created_at_local"];
	if ([local isKindOfClass:[NSString class]] && local.length) {
		return local;
	}
	NSNumber *ts = meta[@"created_at_ts"];
	if ([ts isKindOfClass:[NSNumber class]]) {
		NSDate *date = [NSDate dateWithTimeIntervalSince1970:ts.doubleValue];
		return formatDateString(date, [NSTimeZone localTimeZone]);
	}
	NSString *created = meta[@"created_at"];
	if ([created isKindOfClass:[NSString class]] && created.length) {
		return localizeLegacyDateString(created);
	}
	return @"";
}

static NSString *humanSizeString(unsigned long long sizeBytes) {
	double size = (double)sizeBytes;
	if (size >= 1024.0 * 1024.0 * 1024.0) {
		return [NSString stringWithFormat:@"%.2f GB", size / (1024.0 * 1024.0 * 1024.0)];
	}
	if (size >= 1024.0 * 1024.0) {
		return [NSString stringWithFormat:@"%.2f MB", size / (1024.0 * 1024.0)];
	}
	if (size >= 1024.0) {
		return [NSString stringWithFormat:@"%.0f KB", size / 1024.0];
	}
	return [NSString stringWithFormat:@"%.0f B", size];
}

static id jsonSafeValue(id value) {
	if (!value) {
		return nil;
	}
	if ([value isKindOfClass:[NSData class]]) {
		NSString *b64 = [(NSData *)value base64EncodedStringWithOptions:0];
		return b64 ? @{ @"__b64": b64 } : nil;
	}
	if ([value isKindOfClass:[NSDate class]]) {
		return @{ @"__date": @([(NSDate *)value timeIntervalSince1970]) };
	}
	return value;
}

static id decodeJsonValue(id value) {
	if (![value isKindOfClass:[NSDictionary class]]) {
		return value;
	}
	NSDictionary *dict = (NSDictionary *)value;
	NSString *b64 = dict[@"__b64"];
	if ([b64 isKindOfClass:[NSString class]]) {
		return [[NSData alloc] initWithBase64EncodedString:b64 options:0];
	}
	NSNumber *dateNumber = dict[@"__date"];
	if ([dateNumber isKindOfClass:[NSNumber class]]) {
		return [NSDate dateWithTimeIntervalSince1970:dateNumber.doubleValue];
	}
	return value;
}

static NSString *buildInsertSQLForTable(NSString *table, NSArray<NSString *> *columns, NSString *whereClause) {
	if (!table.length || columns.count == 0) {
		return @"";
	}
	NSMutableArray<NSString *> *quotedColumns = [NSMutableArray array];
	NSMutableArray<NSString *> *valueParts = [NSMutableArray array];
	for (NSString *col in columns) {
		[quotedColumns addObject:col];
		[valueParts addObject:[NSString stringWithFormat:@"quote(%@)", col]];
	}
	NSString *columnsSQL = [quotedColumns componentsJoinedByString:@","];
	NSString *valuesSQL = [valueParts componentsJoinedByString:@" || ',' || "];
	NSString *whereSQL = whereClause.length ? [NSString stringWithFormat:@" WHERE %@", whereClause] : @"";
	return [NSString stringWithFormat:@"SELECT 'INSERT OR REPLACE INTO %@ (%@) VALUES (' || %@ || ');' FROM %@%@;",
			table, columnsSQL, valuesSQL, table, whereSQL];
}

static void fixOwnership(NSString *path) {
	if (!path.length) {
		return;
	}
	runCommandAndCaptureOutput(@[@"/usr/sbin/chown", @"-R", @"mobile:mobile", path], nil);
}

static BOOL fileContainsNeedle(NSString *path, NSData *needle, NSUInteger maxBytes) {
	NSFileManager *fm = [NSFileManager defaultManager];
	NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
	if (!attrs) {
		return NO;
	}
	NSNumber *sizeNum = attrs[NSFileSize];
	if (sizeNum && sizeNum.unsignedIntegerValue > maxBytes) {
		return NO;
	}
	NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
	if (!handle) {
		return NO;
	}
	@try {
		NSData *data = [handle readDataToEndOfFile];
		if (!data.length) {
			return NO;
		}
		return [data rangeOfData:needle options:0 range:NSMakeRange(0, data.length)].location != NSNotFound;
	} @catch (NSException *exception) {
		return NO;
	} @finally {
		[handle closeFile];
	}
}

static NSArray<NSString *> *searchDirectoryForNeedle(NSString *rootPath, NSData *needle, NSUInteger maxBytes, NSUInteger limit) {
	if (!rootPath.length) {
		return @[];
	}
	NSFileManager *fm = [NSFileManager defaultManager];
	NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:rootPath];
	NSMutableArray<NSString *> *matches = [NSMutableArray array];
	for (NSString *relativePath in enumerator) {
		if (matches.count >= limit) {
			break;
		}
		NSString *fullPath = [rootPath stringByAppendingPathComponent:relativePath];
		BOOL isDir = NO;
		if ([fm fileExistsAtPath:fullPath isDirectory:&isDir] && !isDir) {
			if (fileContainsNeedle(fullPath, needle, maxBytes)) {
				[matches addObject:fullPath];
			}
		}
	}
	return matches;
}

static NSArray<NSString *> *searchPathsForNeedle(NSArray<NSString *> *roots, NSData *needle, NSUInteger maxBytes, NSUInteger limit) {
	NSMutableArray<NSString *> *all = [NSMutableArray array];
	for (NSString *root in roots) {
		if (all.count >= limit) {
			break;
		}
		NSArray<NSString *> *found = searchDirectoryForNeedle(root, needle, maxBytes, limit - all.count);
		if (found.count) {
			[all addObjectsFromArray:found];
		}
	}
	return all;
}

static NSDictionary *findStringInContainers(NSString *needleString) {
	if (!needleString.length) {
		return @{ @"ok": @NO, @"error": @"Missing search string" };
	}
	NSData *needle = [needleString dataUsingEncoding:NSUTF8StringEncoding];
	if (!needle.length) {
		return @{ @"ok": @NO, @"error": @"Invalid search string" };
	}

	NSUInteger maxBytes = 300 * 1024 * 1024;
	NSUInteger limit = 50;

	NSString *dataPath = appDataContainerPath();
	NSMutableArray<NSDictionary *> *results = [NSMutableArray array];
	if (dataPath.length) {
		NSArray<NSString *> *found = searchDirectoryForNeedle(dataPath, needle, maxBytes, limit);
		if (found.count) {
			[results addObject:@{ @"scope": @"data", @"paths": found }];
		}
	}

	NSMutableArray *groupResults = [NSMutableArray array];
	NSArray<NSDictionary *> *specs = containerSpecs();
	for (NSDictionary *spec in specs) {
		NSString *type = spec[@"type"] ?: @"";
		if (![type isEqualToString:@"group"]) {
			continue;
		}
		NSString *identifier = spec[@"identifier"];
		NSString *path = appGroupContainerPath(identifier);
		if (!path.length) {
			continue;
		}
		NSArray<NSString *> *found = searchDirectoryForNeedle(path, needle, maxBytes, limit);
		if (found.count) {
			[groupResults addObject:@{ @"identifier": identifier ?: @"", @"paths": found }];
		}
	}
	if (groupResults.count) {
		[results addObject:@{ @"scope": @"groups", @"groups": groupResults }];
	}

	return @{ @"ok": @YES, @"matches": results };
}

static NSDictionary *findStringDeep(NSString *needleString) {
	if (!needleString.length) {
		return @{ @"ok": @NO, @"error": @"Missing search string" };
	}
	NSData *needle = [needleString dataUsingEncoding:NSUTF8StringEncoding];
	if (!needle.length) {
		return @{ @"ok": @NO, @"error": @"Invalid search string" };
	}

	NSUInteger maxBytes = 50 * 1024 * 1024;
	NSUInteger limit = 200;

	NSMutableArray<NSDictionary *> *results = [NSMutableArray array];

	NSDictionary *containerResult = findStringInContainers(needleString);
	if ([containerResult[@"ok"] boolValue] && [containerResult[@"matches"] count]) {
		[results addObjectsFromArray:containerResult[@"matches"]];
	}

	NSArray<NSString *> *systemRoots = @[
		@"/var/mobile/Library/Preferences",
		@"/var/mobile/Library/Caches",
		@"/var/mobile/Library/Application Support",
		@"/var/mobile/Library/Safari",
		@"/var/mobile/Library/Saved Application State",
		@"/var/mobile/Library/Keyboard",
		@"/var/mobile/Library/KeyboardServices",
		@"/var/mobile/Library/Accounts",
		@"/var/mobile/Library/Keychains",
		@"/var/Keychains",
		@"/var/mobile/Containers/Shared/SystemGroup",
		@"/var/mobile/Containers/Data/System"
	];
	NSArray<NSString *> *systemFound = searchPathsForNeedle(systemRoots, needle, maxBytes, limit);
	if (systemFound.count) {
		[results addObject:@{ @"scope": @"system", @"paths": systemFound }];
	}

	return @{ @"ok": @YES, @"matches": results };
}


static NSString *appBundlePath(void) {
	loadPrivateFrameworks();
	Class LSApplicationProxy = NSClassFromString(@"LSApplicationProxy");
	if (!LSApplicationProxy) {
		return nil;
	}
	SEL sel = NSSelectorFromString(@"applicationProxyForIdentifier:");
	if (![LSApplicationProxy respondsToSelector:sel]) {
		return nil;
	}
	id proxy = ((id (*)(id, SEL, id))objc_msgSend)(LSApplicationProxy, sel, kAppBundleID);
	if (!proxy) {
		return nil;
	}
	if ([proxy respondsToSelector:@selector(bundleURL)]) {
		NSURL *url = [proxy bundleURL];
		return url.path;
	}
	if ([proxy respondsToSelector:NSSelectorFromString(@"bundleContainerURL")]) {
		NSURL *url = ((NSURL *(*)(id, SEL))objc_msgSend)(proxy, NSSelectorFromString(@"bundleContainerURL"));
		return url.path;
	}
	return nil;
}

static NSString *fallbackBundlePath(void) {
	NSString *basePath = @"/var/containers/Bundle/Application";
	NSFileManager *fm = [NSFileManager defaultManager];
	NSArray<NSString *> *children = [fm contentsOfDirectoryAtPath:basePath error:nil];
	for (NSString *child in children) {
		NSString *candidate = [[basePath stringByAppendingPathComponent:child] stringByAppendingPathComponent:@"Facebook.app"];
		BOOL isDir = NO;
		if ([fm fileExistsAtPath:candidate isDirectory:&isDir] && isDir) {
			return candidate;
		}
	}
	return nil;
}

static NSString *findContainerPathByMetadata(NSString *basePath, NSString *identifier) {
	if (!basePath.length || !identifier.length) {
		return nil;
	}
	NSFileManager *fm = [NSFileManager defaultManager];
	NSArray<NSString *> *children = [fm contentsOfDirectoryAtPath:basePath error:nil];
	NSData *needle = [identifier dataUsingEncoding:NSUTF8StringEncoding];
	if (!needle.length) {
		return nil;
	}
	for (NSString *child in children) {
		NSString *containerPath = [basePath stringByAppendingPathComponent:child];
		NSString *metaPath = [containerPath stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
		if (![fm fileExistsAtPath:metaPath]) {
			continue;
		}
		NSData *data = [NSData dataWithContentsOfFile:metaPath];
		if (!data.length) {
			continue;
		}
		NSRange found = [data rangeOfData:needle options:0 range:NSMakeRange(0, data.length)];
		if (found.location != NSNotFound) {
			return containerPath;
		}
	}
	return nil;
}

static BOOL isExistingDirectory(NSString *path) {
	if (!path.length) {
		return NO;
	}
	BOOL isDir = NO;
	return [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDir] && isDir;
}

static BOOL containerHasFacebookMarkers(NSString *path) {
	if (!path.length) {
		return NO;
	}
	NSFileManager *fm = [NSFileManager defaultManager];
	NSString *marker1 = [path stringByAppendingPathComponent:@"Library/Preferences/com.facebook.Facebook.plist"];
	NSString *marker2 = [path stringByAppendingPathComponent:@"Documents/com.facebook.Facebook.preferences"];
	NSString *marker3 = [path stringByAppendingPathComponent:@"Library/Application Support/com.facebook.Facebook"];
	NSString *marker4 = [path stringByAppendingPathComponent:@"Library/Caches/com.facebook.Facebook.MosaicIGImageDiskCache"];
	return ([fm fileExistsAtPath:marker1] ||
			[fm fileExistsAtPath:marker2] ||
			[fm fileExistsAtPath:marker3] ||
			[fm fileExistsAtPath:marker4]);
}

static NSDate *containerMarkerDate(NSString *path) {
	if (!path.length) {
		return nil;
	}
	NSFileManager *fm = [NSFileManager defaultManager];
	NSArray<NSString *> *markers = @[
		@"Library/Preferences/com.facebook.Facebook.plist",
		@"Documents/com.facebook.Facebook.preferences",
		@"Library/Application Support/com.facebook.Facebook",
		@"Library/Caches/com.facebook.Facebook.MosaicIGImageDiskCache"
	];
	NSDate *bestDate = nil;
	for (NSString *marker in markers) {
		NSString *markerPath = [path stringByAppendingPathComponent:marker];
		NSDictionary *attrs = [fm attributesOfItemAtPath:markerPath error:nil];
		NSDate *modDate = attrs[NSFileModificationDate] ?: attrs[NSFileCreationDate];
		if (!modDate) {
			continue;
		}
		if (!bestDate || [modDate compare:bestDate] == NSOrderedDescending) {
			bestDate = modDate;
		}
	}
	return bestDate;
}

static NSString *findDataContainerByMarkers(void) {
	NSFileManager *fm = [NSFileManager defaultManager];
	NSString *basePath = kDataAppRoot;
	BOOL isDir = NO;
	if (![fm fileExistsAtPath:basePath isDirectory:&isDir] || !isDir) {
		return nil;
	}
	NSArray<NSString *> *children = [fm contentsOfDirectoryAtPath:basePath error:nil];
	NSString *bestPath = nil;
	NSDate *bestDate = nil;
	for (NSString *child in children) {
		NSString *candidate = [basePath stringByAppendingPathComponent:child];
		if (![fm fileExistsAtPath:candidate isDirectory:&isDir] || !isDir) {
			continue;
		}
		NSDate *markerDate = containerMarkerDate(candidate);
		if (!markerDate) {
			if (!containerHasFacebookMarkers(candidate)) {
				continue;
			}
			NSDictionary *attrs = [fm attributesOfItemAtPath:candidate error:nil];
			markerDate = attrs[NSFileModificationDate] ?: attrs[NSFileCreationDate];
		}
		if (!bestDate || (markerDate && [markerDate compare:bestDate] == NSOrderedDescending)) {
			bestDate = markerDate;
			bestPath = candidate;
		} else if (!bestDate && !bestPath) {
			bestPath = candidate;
		}
	}
	return bestPath;
}

static NSString *appDataContainerPath(void) {
	loadPrivateFrameworks();
	NSString *lsPath = nil;
	NSString *mcmPath = nil;
	Class LSApplicationProxy = NSClassFromString(@"LSApplicationProxy");
	if (LSApplicationProxy) {
		SEL sel = NSSelectorFromString(@"applicationProxyForIdentifier:");
		if ([LSApplicationProxy respondsToSelector:sel]) {
			id proxy = ((id (*)(id, SEL, id))objc_msgSend)(LSApplicationProxy, sel, kAppBundleID);
			SEL dataSel = NSSelectorFromString(@"dataContainerURL");
			if (proxy && [proxy respondsToSelector:dataSel]) {
				NSURL *url = ((NSURL *(*)(id, SEL))objc_msgSend)(proxy, dataSel);
				if (url.path.length && isExistingDirectory(url.path)) {
					lsPath = url.path;
					if (containerHasFacebookMarkers(lsPath)) {
						return lsPath;
					}
				}
			}
		}
	}

	Class MCMAppDataContainer = NSClassFromString(@"MCMAppDataContainer");
	if (MCMAppDataContainer) {
		SEL sel = NSSelectorFromString(@"containerWithIdentifier:error:");
		if ([MCMAppDataContainer respondsToSelector:sel]) {
			NSError *error = nil;
			id container = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(MCMAppDataContainer, sel, kAppBundleID, &error);
			if (container) {
				if ([container respondsToSelector:@selector(url)]) {
					NSURL *url = ((NSURL *(*)(id, SEL))objc_msgSend)(container, @selector(url));
					if (isExistingDirectory(url.path)) {
						mcmPath = url.path;
						if (containerHasFacebookMarkers(mcmPath)) {
							return mcmPath;
						}
					}
				}
				if ([container respondsToSelector:NSSelectorFromString(@"containerURL")]) {
					NSURL *url = ((NSURL *(*)(id, SEL))objc_msgSend)(container, NSSelectorFromString(@"containerURL"));
					if (isExistingDirectory(url.path)) {
						mcmPath = url.path;
						if (containerHasFacebookMarkers(mcmPath)) {
							return mcmPath;
						}
					}
				}
			}
		}
	}
	NSString *metaPath = findContainerPathByMetadata(kDataAppRoot, kAppBundleID);
	if (metaPath.length) {
		return metaPath;
	}
	NSString *markerPath = findDataContainerByMarkers();
	if (markerPath.length) {
		return markerPath;
	}
	if (lsPath.length) {
		return lsPath;
	}
	if (mcmPath.length) {
		return mcmPath;
	}
	return metaPath;
}

static NSString *appGroupContainerPath(NSString *groupIdentifier) {
	loadPrivateFrameworks();
	NSURL *fmURL = [[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:groupIdentifier];
	if (fmURL.path.length) {
		return fmURL.path;
	}

	Class LSApplicationProxy = NSClassFromString(@"LSApplicationProxy");
	if (LSApplicationProxy) {
		SEL sel = NSSelectorFromString(@"applicationProxyForIdentifier:");
		if ([LSApplicationProxy respondsToSelector:sel]) {
			id proxy = ((id (*)(id, SEL, id))objc_msgSend)(LSApplicationProxy, sel, kAppBundleID);
			if (proxy) {
				SEL urlsSel = NSSelectorFromString(@"groupContainerURLs");
				if ([proxy respondsToSelector:urlsSel]) {
					id urls = ((id (*)(id, SEL))objc_msgSend)(proxy, urlsSel);
					if ([urls isKindOfClass:[NSDictionary class]]) {
						NSURL *url = urls[groupIdentifier];
						if ([url isKindOfClass:[NSURL class]] && url.path.length) {
							return url.path;
						}
					}
				}
			}
		}
	}

	Class MCMAppGroupContainer = NSClassFromString(@"MCMAppGroupContainer");
	if (!MCMAppGroupContainer) {
		return nil;
	}
	SEL sel = NSSelectorFromString(@"containerWithIdentifier:error:");
	if (![MCMAppGroupContainer respondsToSelector:sel]) {
		return nil;
	}
	NSError *error = nil;
	id container = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(MCMAppGroupContainer, sel, groupIdentifier, &error);
	if (!container) {
		return nil;
	}
	if ([container respondsToSelector:@selector(url)]) {
		NSURL *url = ((NSURL *(*)(id, SEL))objc_msgSend)(container, @selector(url));
		return url.path;
	}
	if ([container respondsToSelector:NSSelectorFromString(@"containerURL")]) {
		NSURL *url = ((NSURL *(*)(id, SEL))objc_msgSend)(container, NSSelectorFromString(@"containerURL"));
		return url.path;
	}
	return findContainerPathByMetadata(kSharedAppGroupRoot, groupIdentifier);
}

static NSString *pluginContainerPath(NSString *pluginIdentifier) {
	loadPrivateFrameworks();
	Class MCMPluginKitPluginDataContainer = NSClassFromString(@"MCMPluginKitPluginDataContainer");
	if (!MCMPluginKitPluginDataContainer) {
		return nil;
	}
	SEL sel = NSSelectorFromString(@"containerWithIdentifier:error:");
	if (![MCMPluginKitPluginDataContainer respondsToSelector:sel]) {
		return nil;
	}
	NSError *error = nil;
	id container = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(MCMPluginKitPluginDataContainer, sel, pluginIdentifier, &error);
	if (!container) {
		return nil;
	}
	if ([container respondsToSelector:@selector(url)]) {
		NSURL *url = ((NSURL *(*)(id, SEL))objc_msgSend)(container, @selector(url));
		return url.path;
	}
	if ([container respondsToSelector:NSSelectorFromString(@"containerURL")]) {
		NSURL *url = ((NSURL *(*)(id, SEL))objc_msgSend)(container, NSSelectorFromString(@"containerURL"));
		return url.path;
	}
	return findContainerPathByMetadata(kPluginKitRoot, pluginIdentifier);
}

static NSArray<NSString *> *pluginBundleIdentifiers(void) {
	NSString *bundlePath = appBundlePath();
	if (!bundlePath.length) {
		bundlePath = fallbackBundlePath();
	}
	if (!bundlePath.length) {
		return @[];
	}
	NSString *plugInsPath = [bundlePath stringByAppendingPathComponent:@"PlugIns"];
	BOOL isDir = NO;
	if (![[NSFileManager defaultManager] fileExistsAtPath:plugInsPath isDirectory:&isDir] || !isDir) {
		return @[];
	}
	NSMutableArray<NSString *> *identifiers = [NSMutableArray array];
	NSArray<NSString *> *contents = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:plugInsPath error:nil];
	for (NSString *item in contents) {
		if (![item.pathExtension.lowercaseString isEqualToString:@"appex"]) {
			continue;
		}
		NSString *plistPath = [[plugInsPath stringByAppendingPathComponent:item] stringByAppendingPathComponent:@"Info.plist"];
		NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:plistPath];
		NSString *bundleId = plist[@"CFBundleIdentifier"];
		if (bundleId.length) {
			[identifiers addObject:bundleId];
		}
	}
	return identifiers;
}

static NSArray<NSDictionary *> *containerSpecs(void) {
	NSMutableArray<NSDictionary *> *specs = [NSMutableArray array];
	[specs addObject:@{ @"type": @"data", @"identifier": kAppBundleID }];
	[specs addObject:@{ @"type": @"group", @"identifier": @"group.com.facebook.Facebook" }];
	[specs addObject:@{ @"type": @"group", @"identifier": @"group.com.facebook.family" }];
	for (NSString *pluginId in pluginBundleIdentifiers()) {
		[specs addObject:@{ @"type": @"plugin", @"identifier": pluginId }];
	}
	return specs;
}

static NSString *containerPathForSpec(NSDictionary *spec) {
	NSString *type = spec[@"type"];
	NSString *identifier = spec[@"identifier"];
	if ([type isEqualToString:@"data"]) {
		return appDataContainerPath();
	}
	if ([type isEqualToString:@"group"]) {
		return appGroupContainerPath(identifier);
	}
	if ([type isEqualToString:@"plugin"]) {
		return pluginContainerPath(identifier);
	}
	return nil;
}

static BOOL ensureDirectoryExists(NSString *path, NSError **error) {
	if (!path.length) {
		return NO;
	}
	NSFileManager *fm = [NSFileManager defaultManager];
	BOOL isDir = NO;
	if ([fm fileExistsAtPath:path isDirectory:&isDir]) {
		return isDir;
	}
	return [fm createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:error];
}

static BOOL wipeContentsAtPath(NSString *path, NSError **error) {
	if (!path.length) {
		return YES;
	}
	NSFileManager *fm = [NSFileManager defaultManager];
	BOOL isDir = NO;
	if (![fm fileExistsAtPath:path isDirectory:&isDir]) {
		return YES;
	}
	if (!isDir) {
		return [fm removeItemAtPath:path error:error];
	}
	NSArray<NSString *> *contents = [fm contentsOfDirectoryAtPath:path error:error];
	if (!contents) {
		return NO;
	}
	for (NSString *item in contents) {
		NSString *itemPath = [path stringByAppendingPathComponent:item];
		if (![fm removeItemAtPath:itemPath error:error]) {
			return NO;
		}
	}
	return YES;
}

static BOOL wipeContainer(NSString *path, NSError **error) {
	if (!path.length) {
		return YES;
	}
	NSFileManager *fm = [NSFileManager defaultManager];
	NSArray<NSString *> *contents = [fm contentsOfDirectoryAtPath:path error:error];
	if (!contents) {
		return NO;
	}
	for (NSString *item in contents) {
		if ([item isEqualToString:@".com.apple.mobile_container_manager.metadata.plist"]) {
			continue;
		}
		NSString *itemPath = [path stringByAppendingPathComponent:item];
		if (![fm removeItemAtPath:itemPath error:error]) {
			return NO;
		}
	}
	return YES;
}

static BOOL copyContainerContents(NSString *fromPath, NSString *toPath, NSError **error) {
	NSFileManager *fm = [NSFileManager defaultManager];
	NSArray<NSString *> *contents = [fm contentsOfDirectoryAtPath:fromPath error:error];
	if (!contents) {
		return NO;
	}
	// Try tar first; if it outputs anything (stderr redirected), fall back to file copy.
	NSString *tarCommand = [NSString stringWithFormat:@"/bin/tar --xattrs --acls --exclude='.com.apple.mobile_container_manager.metadata.plist' -cpf - -C '%@' . | /bin/tar --xattrs --acls -xpf - -C '%@' 2>&1", fromPath, toPath];
	NSString *tarOutput = runCommandAndCaptureOutput(@[@"/bin/sh", @"-c", tarCommand], nil);
	if (tarOutput.length == 0) {
		return YES;
	}
	for (NSString *item in contents) {
		if ([item isEqualToString:@".com.apple.mobile_container_manager.metadata.plist"]) {
			continue;
		}
		NSString *src = [fromPath stringByAppendingPathComponent:item];
		NSString *dst = [toPath stringByAppendingPathComponent:item];
		if ([fm fileExistsAtPath:dst]) {
			if (![fm removeItemAtPath:dst error:error]) {
				return NO;
			}
		}
		if (![fm copyItemAtPath:src toPath:dst error:error]) {
			return NO;
		}
	}
	return YES;
}

static BOOL copyFileIfExists(NSString *fromPath, NSString *toPath, NSError **error) {
	if (!fromPath.length || !toPath.length) {
		return NO;
	}
	NSFileManager *fm = [NSFileManager defaultManager];
	if (![fm fileExistsAtPath:fromPath]) {
		return YES;
	}
	if ([fm fileExistsAtPath:toPath]) {
		if (![fm removeItemAtPath:toPath error:error]) {
			return NO;
		}
	}
	return [fm copyItemAtPath:fromPath toPath:toPath error:error];
}

static NSDictionary *directoryStats(NSString *path) {
	if (!path.length) {
		return @{ @"exists": @NO };
	}
	NSFileManager *fm = [NSFileManager defaultManager];
	BOOL isDir = NO;
	if (![fm fileExistsAtPath:path isDirectory:&isDir] || !isDir) {
		return @{ @"exists": @NO, @"path": path ?: @"" };
	}
	unsigned long long sizeBytes = 0;
	unsigned long long fileCount = 0;
	unsigned long long dirCount = 0;
	NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:path];
	for (NSString *file in enumerator) {
		NSString *full = [path stringByAppendingPathComponent:file];
		NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
		if (!attrs) {
			continue;
		}
		NSString *type = attrs[NSFileType];
		if ([type isEqualToString:NSFileTypeDirectory]) {
			dirCount += 1;
			continue;
		}
		if ([type isEqualToString:NSFileTypeRegular]) {
			fileCount += 1;
			sizeBytes += [attrs[NSFileSize] unsignedLongLongValue];
		}
	}
	return @{
		@"exists": @YES,
		@"path": path ?: @"",
		@"files": @(fileCount),
		@"dirs": @(dirCount),
		@"size_bytes": @(sizeBytes),
		@"size": humanSizeString(sizeBytes),
		@"type": @"dir"
	};
}

static NSDictionary *pathStats(NSString *path) {
	if (!path.length) {
		return @{ @"exists": @NO };
	}
	NSFileManager *fm = [NSFileManager defaultManager];
	BOOL isDir = NO;
	if (![fm fileExistsAtPath:path isDirectory:&isDir]) {
		return @{ @"exists": @NO, @"path": path ?: @"" };
	}
	if (isDir) {
		return directoryStats(path);
	}
	NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
	unsigned long long sizeBytes = [attrs[NSFileSize] unsignedLongLongValue];
	return @{
		@"exists": @YES,
		@"path": path ?: @"",
		@"files": @1,
		@"dirs": @0,
		@"size_bytes": @(sizeBytes),
		@"size": humanSizeString(sizeBytes),
		@"type": @"file"
	};
}

static BOOL copyPathContents(NSString *source, NSString *dest, NSError **error) {
	if (!source.length || !dest.length) {
		return YES;
	}
	NSFileManager *fm = [NSFileManager defaultManager];
	BOOL isDir = NO;
	if (![fm fileExistsAtPath:source isDirectory:&isDir]) {
		return YES;
	}
	if (isDir) {
		if (!ensureDirectoryExists(dest, error)) {
			return NO;
		}
		return copyContainerContents(source, dest, error);
	}
	if (!ensureDirectoryExists([dest stringByDeletingLastPathComponent], error)) {
		return NO;
	}
	if ([fm fileExistsAtPath:dest]) {
		[fm removeItemAtPath:dest error:nil];
	}
	return [fm copyItemAtPath:source toPath:dest error:error];
}

static NSArray<NSDictionary *> *existingExtrasForFacebook(void) {
	NSMutableArray<NSDictionary *> *extras = [NSMutableArray array];
	NSFileManager *fm = [NSFileManager defaultManager];
	for (NSString *path in extraPathsForFacebook()) {
		BOOL isDir = NO;
		if (![fm fileExistsAtPath:path isDirectory:&isDir]) {
			continue;
		}
		NSString *folder = extraFolderNameForPath(path);
		NSMutableDictionary *entry = [[pathStats(path) mutableCopy] ?: [NSMutableDictionary dictionary] mutableCopy];
		entry[@"path"] = path ?: @"";
		entry[@"folder"] = folder ?: @"";
		entry[@"is_dir"] = @(isDir);
		[extras addObject:entry];
	}
	return extras;
}

static NSArray<NSDictionary *> *findLeftoverPaths(NSString *bundleId, NSArray<NSString *> *ignorePaths, NSUInteger limit, NSUInteger maxDepth) {
	if (!bundleId.length) {
		return @[];
	}
	NSFileManager *fm = [NSFileManager defaultManager];
	NSMutableSet<NSString *> *ignoreSet = [NSMutableSet set];
	for (NSString *path in ignorePaths) {
		if (path.length) {
			[ignoreSet addObject:path];
		}
	}
	NSArray<NSString *> *roots = @[
		@"/var/mobile/Library/Preferences",
		@"/var/mobile/Library/Caches",
		@"/var/mobile/Library/Application Support",
		@"/var/mobile/Library/Saved Application State",
		@"/var/mobile/Library/Logs"
	];
	NSMutableArray<NSDictionary *> *results = [NSMutableArray array];
	for (NSString *root in roots) {
		if (results.count >= limit) {
			break;
		}
		NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:root];
		for (NSString *relPath in enumerator) {
			if (results.count >= limit) {
				break;
			}
			NSUInteger depth = [[relPath pathComponents] count];
			if (depth > maxDepth) {
				[enumerator skipDescendants];
				continue;
			}
			if ([relPath rangeOfString:bundleId options:NSCaseInsensitiveSearch].location == NSNotFound) {
				continue;
			}
			NSString *fullPath = [root stringByAppendingPathComponent:relPath];
			if ([ignoreSet containsObject:fullPath]) {
				continue;
			}
			NSMutableDictionary *entry = [[pathStats(fullPath) mutableCopy] ?: [NSMutableDictionary dictionary] mutableCopy];
			entry[@"path"] = fullPath ?: @"";
			[results addObject:entry];
		}
	}
	return results;
}

static NSDictionary *listBackups(void) {
	NSFileManager *fm = [NSFileManager defaultManager];
	NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
	BOOL isDir = NO;
	if (![fm fileExistsAtPath:kBackupRoot isDirectory:&isDir] || !isDir) {
		return @{ @"ok": @YES, @"backups": items };
	}

	NSArray<NSString *> *contents = [fm contentsOfDirectoryAtPath:kBackupRoot error:nil];
	NSArray<NSString *> *sorted = [contents sortedArrayUsingSelector:@selector(compare:)];
	for (NSString *name in sorted) {
		NSString *path = [kBackupRoot stringByAppendingPathComponent:name];
		if (![fm fileExistsAtPath:path isDirectory:&isDir] || !isDir) {
			continue;
		}
		NSString *metaPath = [path stringByAppendingPathComponent:@"metadata.json"];
		NSDictionary *meta = nil;
		if ([fm fileExistsAtPath:metaPath]) {
			NSData *data = [NSData dataWithContentsOfFile:metaPath];
			if (data) {
				meta = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
			}
		}
		NSString *createdAt = createdAtForMeta(meta);
		NSDictionary *stats = directoryStats(path);
		unsigned long long sizeBytes = [stats[@"size_bytes"] unsignedLongLongValue];
		NSString *sizeHuman = stats[@"size"] ?: humanSizeString(sizeBytes);
		[items addObject:@{ @"name": name, @"created_at": createdAt, @"size_bytes": @(sizeBytes), @"size": sizeHuman }];
	}
	return @{ @"ok": @YES, @"backups": items };
}

static NSString *latestBackupNameForRoot(NSString *root) {
	if (!root.length) {
		return nil;
	}
	NSFileManager *fm = [NSFileManager defaultManager];
	BOOL isDir = NO;
	if (![fm fileExistsAtPath:root isDirectory:&isDir] || !isDir) {
		return nil;
	}
	NSArray<NSString *> *contents = [fm contentsOfDirectoryAtPath:root error:nil];
	NSArray<NSString *> *sorted = [contents sortedArrayUsingSelector:@selector(compare:)];
	for (NSString *name in [sorted reverseObjectEnumerator]) {
		NSString *path = [root stringByAppendingPathComponent:name];
		if ([fm fileExistsAtPath:path isDirectory:&isDir] && isDir) {
			return name;
		}
	}
	return nil;
}

static void writeCheckFile(NSString *path, NSDictionary *payload) {
	if (!path.length || !payload) {
		return;
	}
	NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:NSJSONWritingPrettyPrinted error:nil];
	if (data) {
		[data writeToFile:path atomically:YES];
	}
}

static NSDictionary *checkBackup(NSString *name, BOOL save) {
	NSString *safeName = safeBackupName(name);
	if (!safeName.length) {
		safeName = latestBackupNameForRoot(kBackupRoot);
	}
	if (!safeName.length) {
		return @{ @"ok": @NO, @"error": @"Missing backup name" };
	}
	NSString *backupPath = [kBackupRoot stringByAppendingPathComponent:safeName];
	NSFileManager *fm = [NSFileManager defaultManager];
	BOOL isDir = NO;
	if (![fm fileExistsAtPath:backupPath isDirectory:&isDir] || !isDir) {
		return @{ @"ok": @NO, @"error": @"Backup not found" };
	}

	NSDictionary *meta = nil;
	NSString *metaPath = [backupPath stringByAppendingPathComponent:@"metadata.json"];
	if ([fm fileExistsAtPath:metaPath]) {
		NSData *data = [NSData dataWithContentsOfFile:metaPath];
		if (data) {
			meta = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
		}
	}

	NSMutableArray<NSDictionary *> *containers = [NSMutableArray array];
	NSArray<NSString *> *contents = [fm contentsOfDirectoryAtPath:backupPath error:nil] ?: @[];
	for (NSString *entry in contents) {
		NSString *entryPath = [backupPath stringByAppendingPathComponent:entry];
		if ([fm fileExistsAtPath:entryPath isDirectory:&isDir] && isDir) {
			NSMutableDictionary *stat = [[directoryStats(entryPath) mutableCopy] ?: [NSMutableDictionary dictionary] mutableCopy];
			stat[@"folder"] = entry;
			[containers addObject:stat];
		}
	}

	NSString *kcPath = [backupPath stringByAppendingPathComponent:@"keychain.json"];
	NSString *kcDbPath = [backupPath stringByAppendingPathComponent:@"keychain_db.sql"];
	NSMutableDictionary *keychain = [NSMutableDictionary dictionary];
	keychain[@"present"] = @([fm fileExistsAtPath:kcPath]);
	keychain[@"db_sql"] = @([fm fileExistsAtPath:kcDbPath]);
	if ([fm fileExistsAtPath:kcPath]) {
		NSData *kcData = [NSData dataWithContentsOfFile:kcPath];
		if (kcData) {
			NSDictionary *kc = [NSJSONSerialization JSONObjectWithData:kcData options:0 error:nil];
			NSArray *items = kc[@"items"];
			NSArray *groups = kc[@"groups"];
			if ([items isKindOfClass:[NSArray class]]) {
				keychain[@"items"] = @([(NSArray *)items count]);
			}
			if ([groups isKindOfClass:[NSArray class]]) {
				keychain[@"groups"] = @([(NSArray *)groups count]);
			}
		}
	}

	NSMutableArray<NSDictionary *> *extrasInfo = [NSMutableArray array];
	NSArray *extrasMeta = [meta[@"extras"] isKindOfClass:[NSArray class]] ? meta[@"extras"] : nil;
	if (extrasMeta.count) {
		for (NSDictionary *entry in extrasMeta) {
			NSString *path = entry[@"path"];
			NSString *folder = entry[@"folder"] ?: (path.length ? extraFolderNameForPath(path) : @"");
			if (!path.length || !folder.length) {
				continue;
			}
			NSString *source = [backupPath stringByAppendingPathComponent:folder];
			if (![fm fileExistsAtPath:source]) {
				continue;
			}
			NSMutableDictionary *stat = [[pathStats(source) mutableCopy] ?: [NSMutableDictionary dictionary] mutableCopy];
			stat[@"path"] = path ?: @"";
			stat[@"folder"] = folder ?: @"";
			stat[@"is_dir"] = entry[@"is_dir"] ?: @NO;
			[extrasInfo addObject:stat];
		}
	} else {
		for (NSString *path in extraPathsForFacebook()) {
			NSString *folder = extraFolderNameForPath(path);
			NSString *source = [backupPath stringByAppendingPathComponent:folder];
			if (![fm fileExistsAtPath:source]) {
				continue;
			}
			NSMutableDictionary *stat = [[pathStats(source) mutableCopy] ?: [NSMutableDictionary dictionary] mutableCopy];
			stat[@"path"] = path ?: @"";
			stat[@"folder"] = folder ?: @"";
			[extrasInfo addObject:stat];
		}
	}

	NSDictionary *total = directoryStats(backupPath);
	NSMutableDictionary *payload = [@{
		@"ok": @YES,
		@"backup": safeName ?: @"",
		@"backup_path": backupPath ?: @"",
		@"created_at": createdAtForMeta(meta),
		@"size_bytes": total[@"size_bytes"] ?: @0,
		@"size": total[@"size"] ?: humanSizeString(0),
		@"containers": containers,
		@"keychain": keychain,
		@"extras": extrasInfo,
		@"extras_count": @(extrasInfo.count)
	} mutableCopy];

	if (save) {
		writeCheckFile([backupPath stringByAppendingPathComponent:@"check.txt"], payload);
		payload[@"saved"] = @"check.txt";
	}
	return payload;
}

static NSDictionary *checkCurrent(BOOL save) {
	NSMutableArray<NSDictionary *> *containers = [NSMutableArray array];
	for (NSDictionary *spec in containerSpecs()) {
		NSString *path = containerPathForSpec(spec);
		NSMutableDictionary *stat = [[directoryStats(path) mutableCopy] ?: [NSMutableDictionary dictionary] mutableCopy];
		stat[@"type"] = spec[@"type"] ?: @"";
		stat[@"identifier"] = spec[@"identifier"] ?: @"";
		[containers addObject:stat];
	}

	NSArray<NSString *> *groups = facebookKeychainGroups();
	NSInteger totalKeychain = 0;
	if (groups.count) {
		NSMutableArray<NSString *> *quoted = [NSMutableArray array];
		for (NSString *group in groups) {
			NSString *escaped = [group stringByReplacingOccurrencesOfString:@"'" withString:@"''"];
			[quoted addObject:[NSString stringWithFormat:@"'%@'", escaped]];
		}
		NSString *where = [NSString stringWithFormat:@"agrp IN (%@)", [quoted componentsJoinedByString:@","]];
		NSString *sql = [NSString stringWithFormat:
						 @"SELECT (SELECT count(*) FROM genp WHERE %@)"
						 @" + (SELECT count(*) FROM inet WHERE %@)"
						 @" + (SELECT count(*) FROM keys WHERE %@)"
						 @" + (SELECT count(*) FROM cert WHERE %@);",
						 where, where, where, where];
		NSString *out = runCommandAndCaptureOutput(@[@"/usr/bin/sqlite3", @"/var/Keychains/keychain-2.db", sql], nil);
		totalKeychain = (NSInteger)[out integerValue];
	}

	NSMutableDictionary *payload = [@{
		@"ok": @YES,
		@"bundle_id": kAppBundleID ?: @"",
		@"containers": containers,
		@"keychain_groups": groups ?: @[],
		@"keychain_items": @(totalKeychain)
	} mutableCopy];

	NSArray<NSDictionary *> *extras = existingExtrasForFacebook();
	payload[@"extras"] = extras;
	payload[@"extras_count"] = @(extras.count);
	NSMutableArray<NSString *> *ignore = [NSMutableArray array];
	for (NSDictionary *entry in extras) {
		NSString *path = entry[@"path"];
		if (path.length) {
			[ignore addObject:path];
		}
	}
	NSArray<NSDictionary *> *leftovers = findLeftoverPaths(kAppBundleID, ignore, 60, 4);
	payload[@"leftovers"] = leftovers;
	payload[@"leftovers_count"] = @(leftovers.count);

	if (save) {
		NSError *error = nil;
		if (ensureDirectoryExists(kBackupRoot, &error)) {
			NSString *path = [kBackupRoot stringByAppendingPathComponent:@"current-check.txt"];
			writeCheckFile(path, payload);
			payload[@"saved"] = @"current-check.txt";
		} else if (error.localizedDescription) {
			payload[@"save_error"] = error.localizedDescription;
		}
	}
	return payload;
}

static NSDictionary *performBackup(NSString *customName) {
	NSError *error = nil;
	NSFileManager *fm = [NSFileManager defaultManager];
	if (!ensureDirectoryExists(kBackupRoot, &error)) {
		return @{ @"ok": @NO, @"error": error.localizedDescription ?: @"Failed to create backup root" };
	}

	NSString *backupName = nil;
	BOOL custom = NO;
	NSString *sanitized = safeBackupName(customName);
	if (sanitized.length) {
		backupName = sanitized;
		custom = YES;
	} else {
		NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
		formatter.dateFormat = @"yyyyMMdd-HHmmss";
		backupName = [formatter stringFromDate:[NSDate date]];
	}
	NSString *backupPath = [kBackupRoot stringByAppendingPathComponent:backupName];
	BOOL exists = NO;
	if ([fm fileExistsAtPath:backupPath isDirectory:&exists] && exists) {
		return @{ @"ok": @NO, @"error": @"Backup name exists" };
	}
	if (!ensureDirectoryExists(backupPath, &error)) {
		return @{ @"ok": @NO, @"error": error.localizedDescription ?: @"Failed to create backup directory" };
	}

	NSArray<NSDictionary *> *specs = containerSpecs();
	NSMutableArray<NSDictionary *> *savedSpecs = [NSMutableArray array];

	for (NSDictionary *spec in specs) {
		NSString *path = containerPathForSpec(spec);
		if (!path.length) {
			continue;
		}
		NSString *type = spec[@"type"];
		NSString *identifier = spec[@"identifier"];
		NSString *folder = safeFolderNameForTypeAndIdentifier(type, identifier);
		NSString *dest = [backupPath stringByAppendingPathComponent:folder];
		if (!ensureDirectoryExists(dest, &error)) {
			return @{ @"ok": @NO, @"error": error.localizedDescription ?: @"Failed to create backup container folder" };
		}
		if (!copyContainerContents(path, dest, &error)) {
			return @{ @"ok": @NO, @"error": error.localizedDescription ?: @"Failed to copy container contents" };
		}
		[savedSpecs addObject:spec];
	}

	NSMutableArray<NSDictionary *> *savedExtras = [NSMutableArray array];
	for (NSString *path in extraPathsForFacebook()) {
		BOOL isDir = NO;
		if (![fm fileExistsAtPath:path isDirectory:&isDir]) {
			continue;
		}
		NSString *folder = extraFolderNameForPath(path);
		NSString *dest = [backupPath stringByAppendingPathComponent:folder];
		if (!copyPathContents(path, dest, &error)) {
			return @{ @"ok": @NO, @"error": error.localizedDescription ?: @"Failed to backup extra data", @"path": path ?: @"" };
		}
		[savedExtras addObject:@{ @"path": path ?: @"", @"folder": folder ?: @"", @"is_dir": @(isDir) }];
	}

	NSString *groupPath = appGroupContainerPath(@"group.com.facebook.Facebook");
	NSString *destCookies = [backupPath stringByAppendingPathComponent:@"cookies.json"];
	NSString *destToken = [backupPath stringByAppendingPathComponent:@"token.json"];
	BOOL copiedCookies = NO;
	BOOL copiedToken = NO;
	if (groupPath.length) {
		NSString *sourceCookies = [groupPath stringByAppendingPathComponent:kCookieExportFile];
		NSString *sourceToken = [groupPath stringByAppendingPathComponent:kTokenExportFile];
		if ([fm fileExistsAtPath:sourceCookies]) {
			copiedCookies = copyFileIfExists(sourceCookies, destCookies, &error);
		}
		if ([fm fileExistsAtPath:sourceToken]) {
			copiedToken = copyFileIfExists(sourceToken, destToken, &error);
		}
	}
	if (!copiedCookies || !copiedToken) {
		NSString *dataPath = appDataContainerPath();
		if (dataPath.length) {
			NSString *cacheDir = [dataPath stringByAppendingPathComponent:@"Library/Caches/SonFB"];
			NSString *sourceCookies = [cacheDir stringByAppendingPathComponent:@"cookies.json"];
			NSString *sourceToken = [cacheDir stringByAppendingPathComponent:@"token.json"];
			if (!copiedCookies && [fm fileExistsAtPath:sourceCookies]) {
				copiedCookies = copyFileIfExists(sourceCookies, destCookies, &error);
			}
			if (!copiedToken && [fm fileExistsAtPath:sourceToken]) {
				copiedToken = copyFileIfExists(sourceToken, destToken, &error);
			}
		}
	}

	NSArray<NSString *> *groups = facebookKeychainGroups();
	if (groups.count) {
		NSMutableArray<NSString *> *quoted = [NSMutableArray array];
		for (NSString *group in groups) {
			[quoted addObject:[NSString stringWithFormat:@"'%@'", group]];
		}
		NSString *groupWhere = [NSString stringWithFormat:@"agrp IN (%@)", [quoted componentsJoinedByString:@","]];
		NSString *genpText = @"(svce LIKE '%facebook%' OR acct LIKE '%facebook%' OR labl LIKE '%facebook%' OR desc LIKE '%facebook%' OR gena LIKE '%facebook%')";
		NSString *inetText = @"(srvr LIKE '%facebook%' OR acct LIKE '%facebook%' OR labl LIKE '%facebook%' OR sdmn LIKE '%facebook%')";
		NSString *keysText = @"(labl LIKE '%facebook%' OR alis LIKE '%facebook%')";
		NSString *certText = @"(labl LIKE '%facebook%' OR subj LIKE '%facebook%' OR issr LIKE '%facebook%')";
		NSString *genpWhere = [NSString stringWithFormat:@"%@ OR %@", groupWhere, genpText];
		NSString *inetWhere = [NSString stringWithFormat:@"%@ OR %@", groupWhere, inetText];
		NSString *keysWhere = [NSString stringWithFormat:@"%@ OR %@", groupWhere, keysText];
		NSString *certWhere = [NSString stringWithFormat:@"%@ OR %@", groupWhere, certText];

		NSArray<NSString *> *genpColumns = @[
			@"cdat", @"mdat", @"desc", @"icmt", @"crtr", @"type", @"scrp", @"labl", @"alis",
			@"invi", @"nega", @"cusi", @"prot", @"acct", @"svce", @"gena", @"data", @"agrp",
			@"pdmn", @"sync", @"tomb", @"sha1", @"vwht", @"tkid", @"musr", @"UUID", @"sysb",
			@"pcss", @"pcsk", @"pcsi", @"persistref"
		];
		NSArray<NSString *> *inetColumns = @[
			@"cdat", @"mdat", @"desc", @"icmt", @"crtr", @"type", @"scrp", @"labl", @"alis",
			@"invi", @"nega", @"cusi", @"prot", @"acct", @"sdmn", @"srvr", @"ptcl", @"atyp",
			@"port", @"path", @"data", @"agrp", @"pdmn", @"sync", @"tomb", @"sha1", @"vwht",
			@"tkid", @"musr", @"UUID", @"sysb", @"pcss", @"pcsk", @"pcsi", @"persistref"
		];
		NSArray<NSString *> *keysColumns = @[
			@"cdat", @"mdat", @"kcls", @"labl", @"alis", @"perm", @"priv", @"modi", @"klbl",
			@"atag", @"crtr", @"type", @"bsiz", @"esiz", @"sdat", @"edat", @"sens", @"asen",
			@"extr", @"next", @"encr", @"decr", @"drve", @"sign", @"vrfy", @"snrc", @"vyrc",
			@"wrap", @"unwp", @"data", @"agrp", @"pdmn", @"sync", @"tomb", @"sha1", @"vwht",
			@"tkid", @"musr", @"UUID", @"sysb", @"pcss", @"pcsk", @"pcsi", @"persistref"
		];
		NSArray<NSString *> *certColumns = @[
			@"cdat", @"mdat", @"ctyp", @"cenc", @"labl", @"alis", @"subj", @"issr", @"slnr",
			@"skid", @"pkhh", @"data", @"agrp", @"pdmn", @"sync", @"tomb", @"sha1", @"vwht",
			@"tkid", @"musr", @"UUID", @"sysb", @"pcss", @"pcsk", @"pcsi", @"persistref"
		];

		NSString *genpSQL = buildInsertSQLForTable(@"genp", genpColumns, genpWhere);
		NSString *inetSQL = buildInsertSQLForTable(@"inet", inetColumns, inetWhere);
		NSString *keysSQL = buildInsertSQLForTable(@"keys", keysColumns, keysWhere);
		NSString *certSQL = buildInsertSQLForTable(@"cert", certColumns, certWhere);

		NSString *uuidSubquery = [NSString stringWithFormat:@"(SELECT UUID FROM genp WHERE %@ UNION SELECT UUID FROM inet WHERE %@ UNION SELECT UUID FROM keys WHERE %@ UNION SELECT UUID FROM cert WHERE %@)", genpWhere, inetWhere, keysWhere, certWhere];
		NSString *currentItemsWhere = [NSString stringWithFormat:@"currentItemUUID IN %@", uuidSubquery];
		NSString *ckmirrorWhere = [NSString stringWithFormat:@"UUID IN %@ OR parentKeyUUID IN %@", uuidSubquery, uuidSubquery];
		NSArray<NSString *> *currentItemsColumns = @[ @"ckzone", @"identifier", @"currentItemUUID", @"state", @"ckrecord" ];
		NSArray<NSString *> *ckmirrorColumns = @[ @"ckzone", @"UUID", @"parentKeyUUID", @"gencount", @"wrappedkey", @"encitem", @"ckrecord", @"encver", @"wascurrent", @"pcss", @"pcsk", @"pcsi" ];
		NSString *currentItemsSQL = buildInsertSQLForTable(@"currentitems", currentItemsColumns, currentItemsWhere);
		NSString *ckmirrorSQL = buildInsertSQLForTable(@"ckmirror", ckmirrorColumns, ckmirrorWhere);

		NSString *genpOut = runCommandAndCaptureOutput(@[@"/usr/bin/sqlite3", @"/var/Keychains/keychain-2.db", genpSQL], nil);
		NSString *inetOut = runCommandAndCaptureOutput(@[@"/usr/bin/sqlite3", @"/var/Keychains/keychain-2.db", inetSQL], nil);
		NSString *keysOut = runCommandAndCaptureOutput(@[@"/usr/bin/sqlite3", @"/var/Keychains/keychain-2.db", keysSQL], nil);
		NSString *certOut = runCommandAndCaptureOutput(@[@"/usr/bin/sqlite3", @"/var/Keychains/keychain-2.db", certSQL], nil);
		NSString *currentItemsOut = runCommandAndCaptureOutput(@[@"/usr/bin/sqlite3", @"/var/Keychains/keychain-2.db", currentItemsSQL], nil);
		NSString *ckmirrorOut = runCommandAndCaptureOutput(@[@"/usr/bin/sqlite3", @"/var/Keychains/keychain-2.db", ckmirrorSQL], nil);
		NSMutableString *combined = [NSMutableString string];
		[combined appendString:@"BEGIN TRANSACTION;\n"];
		[combined appendFormat:@"DELETE FROM genp WHERE %@;\n", genpWhere];
		[combined appendFormat:@"DELETE FROM inet WHERE %@;\n", inetWhere];
		[combined appendFormat:@"DELETE FROM keys WHERE %@;\n", keysWhere];
		[combined appendFormat:@"DELETE FROM cert WHERE %@;\n", certWhere];
		[combined appendFormat:@"DELETE FROM currentitems WHERE %@;\n", currentItemsWhere];
		[combined appendFormat:@"DELETE FROM ckmirror WHERE %@;\n", ckmirrorWhere];
		if (genpOut.length) {
			[combined appendString:genpOut];
			if (![genpOut hasSuffix:@"\n"]) {
				[combined appendString:@"\n"];
			}
		}
		if (inetOut.length) {
			[combined appendString:inetOut];
			if (![inetOut hasSuffix:@"\n"]) {
				[combined appendString:@"\n"];
			}
		}
		if (keysOut.length) {
			[combined appendString:keysOut];
			if (![keysOut hasSuffix:@"\n"]) {
				[combined appendString:@"\n"];
			}
		}
		if (certOut.length) {
			[combined appendString:certOut];
			if (![certOut hasSuffix:@"\n"]) {
				[combined appendString:@"\n"];
			}
		}
		if (currentItemsOut.length) {
			[combined appendString:currentItemsOut];
			if (![currentItemsOut hasSuffix:@"\n"]) {
				[combined appendString:@"\n"];
			}
		}
		if (ckmirrorOut.length) {
			[combined appendString:ckmirrorOut];
			if (![ckmirrorOut hasSuffix:@"\n"]) {
				[combined appendString:@"\n"];
			}
		}
		[combined appendString:@"COMMIT;\n"];

		NSString *kcDbPath = [backupPath stringByAppendingPathComponent:@"keychain_db.sql"];
		[combined writeToFile:kcDbPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
	}

	NSArray *keychainClasses = @[ (id)kSecClassGenericPassword, (id)kSecClassInternetPassword ];
	NSMutableArray *keychainItems = [NSMutableArray array];
	for (id secClass in keychainClasses) {
		NSMutableDictionary *query = [NSMutableDictionary dictionary];
		query[(id)kSecClass] = secClass;
		query[(id)kSecReturnAttributes] = @YES;
		query[(id)kSecReturnData] = @YES;
		query[(id)kSecAttrSynchronizable] = (id)kSecAttrSynchronizableAny;
		query[(id)kSecMatchLimit] = (id)kSecMatchLimitAll;

		CFTypeRef result = NULL;
		OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
		if (status != errSecSuccess || !result) {
			if (result) {
				CFRelease(result);
			}
			continue;
		}
		NSArray *items = CFBridgingRelease(result);
		for (NSDictionary *item in items) {
			if (!isFacebookKeychainItemWithGroups(item, groups)) {
				continue;
			}
			NSMutableDictionary *entry = [NSMutableDictionary dictionary];
			entry[@"class"] = secClass;
			NSMutableDictionary *attrs = [NSMutableDictionary dictionary];
			if (item[(id)kSecAttrAccount]) attrs[(id)kSecAttrAccount] = jsonSafeValue(item[(id)kSecAttrAccount]);
			if (item[(id)kSecAttrService]) attrs[(id)kSecAttrService] = jsonSafeValue(item[(id)kSecAttrService]);
			if (item[(id)kSecAttrAccessGroup]) attrs[(id)kSecAttrAccessGroup] = jsonSafeValue(item[(id)kSecAttrAccessGroup]);
			if (item[(id)kSecAttrLabel]) attrs[(id)kSecAttrLabel] = jsonSafeValue(item[(id)kSecAttrLabel]);
			if (item[(id)kSecAttrGeneric]) attrs[(id)kSecAttrGeneric] = jsonSafeValue(item[(id)kSecAttrGeneric]);
			if (item[(id)kSecAttrServer]) attrs[(id)kSecAttrServer] = jsonSafeValue(item[(id)kSecAttrServer]);
			if (item[(id)kSecAttrPort]) attrs[(id)kSecAttrPort] = jsonSafeValue(item[(id)kSecAttrPort]);
			if (item[(id)kSecAttrProtocol]) attrs[(id)kSecAttrProtocol] = jsonSafeValue(item[(id)kSecAttrProtocol]);
			if (item[(id)kSecAttrAuthenticationType]) attrs[(id)kSecAttrAuthenticationType] = jsonSafeValue(item[(id)kSecAttrAuthenticationType]);
			if (item[(id)kSecAttrPath]) attrs[(id)kSecAttrPath] = jsonSafeValue(item[(id)kSecAttrPath]);
			if (item[(id)kSecAttrSynchronizable]) attrs[(id)kSecAttrSynchronizable] = jsonSafeValue(item[(id)kSecAttrSynchronizable]);
			entry[@"attrs"] = attrs;
			NSData *data = item[(id)kSecValueData];
			if ([data isKindOfClass:[NSData class]]) {
				entry[@"data"] = [data base64EncodedStringWithOptions:0];
			}
			[keychainItems addObject:entry];
		}
	}

	if (keychainItems.count) {
		NSDictionary *kc = @{ @"groups": groups ?: @[], @"items": keychainItems };
		NSData *kcData = [NSJSONSerialization dataWithJSONObject:kc options:NSJSONWritingPrettyPrinted error:nil];
		if (kcData) {
			[kcData writeToFile:[backupPath stringByAppendingPathComponent:@"keychain.json"] atomically:YES];
		}
	}

	fixOwnership(backupPath);

	NSDate *now = [NSDate date];
	NSDictionary *metadata = @{
		@"created_at": formatDateString(now, [NSTimeZone timeZoneWithAbbreviation:@"UTC"]),
		@"created_at_local": formatDateString(now, [NSTimeZone localTimeZone]),
		@"created_at_ts": @([now timeIntervalSince1970]),
		@"name": backupName ?: @"",
		@"custom_name": @(custom),
		@"containers": savedSpecs,
		@"extras": savedExtras
	};
	NSData *metadataData = [NSJSONSerialization dataWithJSONObject:metadata options:NSJSONWritingPrettyPrinted error:nil];
	if (metadataData) {
		[metadataData writeToFile:[backupPath stringByAppendingPathComponent:@"metadata.json"] atomically:YES];
	}
	return @{ @"ok": @YES, @"backup": backupName ?: @"" };
}

static NSDictionary *performRestore(NSString *backupName) {
	if (!backupName.length) {
		return @{ @"ok": @NO, @"error": @"Missing backup name" };
	}
	NSString *backupPath = [kBackupRoot stringByAppendingPathComponent:backupName];
	NSFileManager *fm = [NSFileManager defaultManager];
	BOOL isDir = NO;
	if (![fm fileExistsAtPath:backupPath isDirectory:&isDir] || !isDir) {
		return @{ @"ok": @NO, @"error": @"Backup not found" };
	}

	NSString *metaPath = [backupPath stringByAppendingPathComponent:@"metadata.json"];
	NSData *metaData = [NSData dataWithContentsOfFile:metaPath];
	NSDictionary *meta = metaData ? [NSJSONSerialization JSONObjectWithData:metaData options:0 error:nil] : nil;
	NSArray<NSDictionary *> *specs = meta[@"containers"];
	if (!specs.count) {
		specs = containerSpecs();
	}

	NSError *error = nil;
	(void)runCommandAndCaptureOutput(@[@"/usr/bin/killall", @"Facebook"], nil);
	for (NSDictionary *spec in specs) {
		NSString *type = spec[@"type"];
		NSString *identifier = spec[@"identifier"];
		NSString *folder = safeFolderNameForTypeAndIdentifier(type, identifier);
		NSString *source = [backupPath stringByAppendingPathComponent:folder];
		if (![fm fileExistsAtPath:source isDirectory:&isDir] || !isDir) {
			continue;
		}
		NSString *dest = containerPathForSpec(spec);
		if (!dest.length) {
			continue;
		}
		if (!wipeContainer(dest, &error)) {
			return @{ @"ok": @NO, @"error": error.localizedDescription ?: @"Failed to wipe container before restore" };
		}
		if (!copyContainerContents(source, dest, &error)) {
			return @{ @"ok": @NO, @"error": error.localizedDescription ?: @"Failed to restore container contents" };
		}
		fixOwnership(dest);
	}

	NSInteger extrasRestored = 0;
	NSArray *extrasMeta = [meta[@"extras"] isKindOfClass:[NSArray class]] ? meta[@"extras"] : nil;
	NSMutableArray<NSDictionary *> *extras = [NSMutableArray array];
	if (extrasMeta.count) {
		[extras addObjectsFromArray:extrasMeta];
	} else {
		for (NSString *path in extraPathsForFacebook()) {
			NSString *folder = extraFolderNameForPath(path);
			NSString *source = [backupPath stringByAppendingPathComponent:folder];
			BOOL extraIsDir = NO;
			if (![fm fileExistsAtPath:source isDirectory:&extraIsDir]) {
				continue;
			}
			[extras addObject:@{ @"path": path ?: @"", @"folder": folder ?: @"", @"is_dir": @(extraIsDir) }];
		}
	}

	for (NSDictionary *entry in extras) {
		NSString *path = entry[@"path"];
		NSString *folder = entry[@"folder"] ?: (path.length ? extraFolderNameForPath(path) : @"");
		if (!path.length || !folder.length) {
			continue;
		}
		NSString *source = [backupPath stringByAppendingPathComponent:folder];
		BOOL sourceIsDir = NO;
		if (![fm fileExistsAtPath:source isDirectory:&sourceIsDir]) {
			continue;
		}
		if (sourceIsDir) {
			if (!ensureDirectoryExists(path, &error)) {
				return @{ @"ok": @NO, @"error": error.localizedDescription ?: @"Failed to prepare extra path", @"path": path ?: @"" };
			}
			if (!wipeContentsAtPath(path, &error)) {
				return @{ @"ok": @NO, @"error": error.localizedDescription ?: @"Failed to wipe extra data", @"path": path ?: @"" };
			}
			if (!copyContainerContents(source, path, &error)) {
				return @{ @"ok": @NO, @"error": error.localizedDescription ?: @"Failed to restore extra data", @"path": path ?: @"" };
			}
		} else {
			if (!ensureDirectoryExists([path stringByDeletingLastPathComponent], &error)) {
				return @{ @"ok": @NO, @"error": error.localizedDescription ?: @"Failed to prepare extra file", @"path": path ?: @"" };
			}
			[fm removeItemAtPath:path error:nil];
			if (![fm copyItemAtPath:source toPath:path error:&error]) {
				return @{ @"ok": @NO, @"error": error.localizedDescription ?: @"Failed to restore extra file", @"path": path ?: @"" };
			}
		}
		fixOwnership(path);
		extrasRestored += 1;
	}

	NSString *kcPath = [backupPath stringByAppendingPathComponent:@"keychain.json"];
	NSInteger keychainAdded = 0;
	NSInteger keychainFailed = 0;
	OSStatus lastKeychainError = errSecSuccess;
	if ([fm fileExistsAtPath:kcPath]) {
		NSData *kcData = [NSData dataWithContentsOfFile:kcPath];
		NSDictionary *kc = kcData ? [NSJSONSerialization JSONObjectWithData:kcData options:0 error:nil] : nil;
		NSArray *items = [kc[@"items"] isKindOfClass:[NSArray class]] ? kc[@"items"] : @[];
		for (NSDictionary *entry in items) {
			id secClass = entry[@"class"];
			NSDictionary *attrs = entry[@"attrs"];
			if (!secClass || ![attrs isKindOfClass:[NSDictionary class]]) {
				continue;
			}
			NSMutableDictionary *query = [attrs mutableCopy];
			query[(id)kSecClass] = secClass;
			query[(id)kSecAttrSynchronizable] = (id)kSecAttrSynchronizableAny;
			SecItemDelete((__bridge CFDictionaryRef)query);

			NSMutableDictionary *add = [attrs mutableCopy];
			add[(id)kSecClass] = secClass;
			add[(id)kSecAttrSynchronizable] = (id)kSecAttrSynchronizableAny;
			for (NSString *key in [add allKeys]) {
				id value = add[key];
				id decoded = decodeJsonValue(value);
				if (decoded) {
					add[key] = decoded;
				}
			}
			NSString *dataB64 = entry[@"data"];
			if ([dataB64 isKindOfClass:[NSString class]] && dataB64.length) {
				NSData *data = [[NSData alloc] initWithBase64EncodedString:dataB64 options:0];
				if (data) {
					add[(id)kSecValueData] = data;
				}
			}
			OSStatus status = SecItemAdd((__bridge CFDictionaryRef)add, NULL);
			if (status == errSecSuccess) {
				keychainAdded += 1;
			} else {
				keychainFailed += 1;
				lastKeychainError = status;
			}
		}
	}
	NSString *kcDbPath = [backupPath stringByAppendingPathComponent:@"keychain_db.sql"];
	NSString *keychainDbOutput = @"";
	if ([fm fileExistsAtPath:kcDbPath]) {
		runCommandAndCaptureOutput(@[@"/usr/bin/killall", @"-9", @"securityd"], nil);
		NSString *sqlOutput = runCommandAndCaptureOutput(@[@"/usr/bin/sqlite3", @"/var/Keychains/keychain-2.db", [NSString stringWithFormat:@".read %@", kcDbPath]], nil);
		if (sqlOutput.length) {
			keychainDbOutput = sqlOutput;
		}
		runCommandAndCaptureOutput(@[@"/usr/bin/killall", @"-9", @"securityd"], nil);
	}
	NSString *cookiesPath = [backupPath stringByAppendingPathComponent:@"cookies.json"];
	if ([fm fileExistsAtPath:cookiesPath]) {
		NSString *groupPath = appGroupContainerPath(@"group.com.facebook.Facebook");
		NSString *dataPath = appDataContainerPath();
		if (groupPath.length) {
			NSString *dest = [groupPath stringByAppendingPathComponent:kCookieRestoreFile];
			[fm createDirectoryAtPath:[dest stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:nil];
			copyFileIfExists(cookiesPath, dest, nil);
		}
		if (dataPath.length) {
			NSString *dest = [dataPath stringByAppendingPathComponent:kCookieRestoreFile];
			[fm createDirectoryAtPath:[dest stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:nil];
			copyFileIfExists(cookiesPath, dest, nil);
		}
	}
	NSString *tokenPath = [backupPath stringByAppendingPathComponent:@"token.json"];
	if ([fm fileExistsAtPath:tokenPath]) {
		NSString *groupPath = appGroupContainerPath(@"group.com.facebook.Facebook");
		NSString *dataPath = appDataContainerPath();
		if (groupPath.length) {
			NSString *dest = [groupPath stringByAppendingPathComponent:kTokenRestoreFile];
			[fm createDirectoryAtPath:[dest stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:nil];
			copyFileIfExists(tokenPath, dest, nil);
		}
		if (dataPath.length) {
			NSString *dest = [dataPath stringByAppendingPathComponent:kTokenRestoreFile];
			[fm createDirectoryAtPath:[dest stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:nil];
			copyFileIfExists(tokenPath, dest, nil);
		}
	}
	return @{
		@"ok": @YES,
		@"keychain_added": @(keychainAdded),
		@"keychain_failed": @(keychainFailed),
		@"keychain_error": @(lastKeychainError),
		@"keychain_db": [fm fileExistsAtPath:kcDbPath] ? @"restored" : @"missing",
		@"keychain_db_log": keychainDbOutput ?: @"",
		@"extras_restored": @(extrasRestored)
	};
}

static NSDictionary *performWipe(void) {
	NSArray<NSDictionary *> *specs = containerSpecs();
	NSError *error = nil;
	(void)runCommandAndCaptureOutput(@[@"/usr/bin/killall", @"-9", @"Facebook"], nil);
	for (NSDictionary *spec in specs) {
		NSString *path = containerPathForSpec(spec);
		if (!path.length) {
			continue;
		}
		if (!wipeContainer(path, &error)) {
			return @{ @"ok": @NO, @"error": error.localizedDescription ?: @"Failed to wipe container" };
		}
	}
	NSDictionary *extrasResult = wipeExtrasForFacebook();
	if (![extrasResult[@"ok"] boolValue]) {
		return extrasResult;
	}
	(void)runCommandAndCaptureOutput(@[@"/usr/bin/killall", @"-9", @"Facebook"], nil);
	NSMutableDictionary *payload = [@{ @"ok": @YES, @"extras_wiped": extrasResult[@"extras_wiped"] ?: @0 } mutableCopy];
	appendRandomSpoofToPayload(payload);
	return payload;
}

static NSDictionary *wipeExtrasForFacebook(void) {
	NSFileManager *fm = [NSFileManager defaultManager];
	NSError *error = nil;
	NSInteger wiped = 0;
	for (NSString *path in extraPathsForFacebook()) {
		BOOL isDir = NO;
		if (![fm fileExistsAtPath:path isDirectory:&isDir]) {
			continue;
		}
		if (!wipeContentsAtPath(path, &error)) {
			return @{ @"ok": @NO, @"error": error.localizedDescription ?: @"Failed to wipe extra path", @"path": path ?: @"" };
		}
		wiped += 1;
	}
	return @{ @"ok": @YES, @"extras_wiped": @(wiped) };
}

static BOOL isFacebookKeychainItemWithGroups(NSDictionary *item, NSArray<NSString *> *groups) {
	NSString *accessGroup = item[(id)kSecAttrAccessGroup];
	NSString *service = item[(id)kSecAttrService];
	NSString *label = item[(id)kSecAttrLabel];
	NSString *account = item[(id)kSecAttrAccount];
	NSString *generic = nil;
	if ([item[(id)kSecAttrGeneric] isKindOfClass:[NSData class]]) {
		generic = [[NSString alloc] initWithData:item[(id)kSecAttrGeneric] encoding:NSUTF8StringEncoding];
	}
	NSString *haystack = [NSString stringWithFormat:@"%@ %@ %@ %@ %@",
						  accessGroup ?: @"",
						  service ?: @"",
						  label ?: @"",
						  account ?: @"",
						  generic ?: @""].lowercaseString;
	BOOL nameMatch = [haystack containsString:@"facebook"];
	if (accessGroup.length && [[accessGroup lowercaseString] hasPrefix:@"group.com.facebook"]) {
		return YES;
	}
	if (groups.count && accessGroup.length) {
		for (NSString *group in groups) {
			if ([accessGroup isEqualToString:group]) {
				return YES;
			}
		}
	}
	return nameMatch;
}

static NSString *runCommandAndCaptureOutput(NSArray<NSString *> *arguments, NSError **error) {
	if (arguments.count == 0) {
		return nil;
	}
	NSString *launchPath = arguments.firstObject;
	if (![[NSFileManager defaultManager] isExecutableFileAtPath:launchPath]) {
		if (error) {
			*error = [NSError errorWithDomain:@"SonFB" code:3 userInfo:@{ NSLocalizedDescriptionKey: @"Không tìm thấy ldid." }];
		}
		return nil;
	}

	int outPipe[2];
	int errPipe[2];
	if (pipe(outPipe) != 0 || pipe(errPipe) != 0) {
		if (error) {
			*error = [NSError errorWithDomain:@"SonFB" code:4 userInfo:@{ NSLocalizedDescriptionKey: @"Không tạo được pipe." }];
		}
		return nil;
	}

	posix_spawn_file_actions_t actions;
	posix_spawn_file_actions_init(&actions);
	posix_spawn_file_actions_adddup2(&actions, outPipe[1], STDOUT_FILENO);
	posix_spawn_file_actions_adddup2(&actions, errPipe[1], STDERR_FILENO);
	posix_spawn_file_actions_addclose(&actions, outPipe[0]);
	posix_spawn_file_actions_addclose(&actions, errPipe[0]);

	NSMutableArray<NSString *> *argv = [arguments mutableCopy];
	char **cargv = (char **)calloc(argv.count + 1, sizeof(char *));
	for (NSUInteger i = 0; i < argv.count; i++) {
		cargv[i] = (char *)[argv[i] UTF8String];
	}

	pid_t pid = 0;
	extern char **environ;
	int status = posix_spawn(&pid, launchPath.UTF8String, &actions, NULL, cargv, environ);
	posix_spawn_file_actions_destroy(&actions);
	close(outPipe[1]);
	close(errPipe[1]);
	free(cargv);

	if (status != 0) {
		if (error) {
			*error = [NSError errorWithDomain:@"SonFB" code:status userInfo:@{ NSLocalizedDescriptionKey: @"Không chạy được ldid." }];
		}
		return nil;
	}

	NSMutableData *outData = [NSMutableData data];
	char buffer[4096];
	ssize_t bytes = 0;
	while ((bytes = read(outPipe[0], buffer, sizeof(buffer))) > 0) {
		[outData appendBytes:buffer length:(NSUInteger)bytes];
	}
	close(outPipe[0]);
	close(errPipe[0]);
	waitpid(pid, NULL, 0);

	if (outData.length == 0) {
		return nil;
	}
	return [[NSString alloc] initWithData:outData encoding:NSUTF8StringEncoding];
}

static NSArray<NSString *> *facebookKeychainGroups(void) {
	NSString *bundlePath = appBundlePath();
	if (!bundlePath.length) {
		bundlePath = fallbackBundlePath();
	}
	if (!bundlePath.length) {
		return @[];
	}
	NSString *binaryPath = [bundlePath stringByAppendingPathComponent:@"Facebook"];
	NSError *error = nil;
	NSString *entitlements = runCommandAndCaptureOutput(@[@"/usr/bin/ldid", @"-e", binaryPath], &error);
	if (!entitlements.length) {
		return @[];
	}
	NSRange keyRange = [entitlements rangeOfString:@"<key>keychain-access-groups</key>"];
	if (keyRange.location == NSNotFound) {
		return @[];
	}
	NSRange arrayEnd = [entitlements rangeOfString:@"</array>" options:0 range:NSMakeRange(keyRange.location, entitlements.length - keyRange.location)];
	if (arrayEnd.location == NSNotFound) {
		return @[];
	}
	NSString *slice = [entitlements substringWithRange:NSMakeRange(keyRange.location, arrayEnd.location + arrayEnd.length - keyRange.location)];
	NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"<string>\\s*([^<]+)\\s*</string>" options:0 error:nil];
	NSArray<NSTextCheckingResult *> *matches = [regex matchesInString:slice options:0 range:NSMakeRange(0, slice.length)];
	NSMutableArray<NSString *> *groups = [NSMutableArray array];
	for (NSTextCheckingResult *match in matches) {
		if (match.numberOfRanges < 2) {
			continue;
		}
		NSString *group = [slice substringWithRange:[match rangeAtIndex:1]];
		if (group.length) {
			[groups addObject:group];
		}
	}
	NSArray<NSString *> *knownGroups = @[ @"group.com.facebook.Facebook", @"group.com.facebook.family" ];
	for (NSString *group in knownGroups) {
		if (![groups containsObject:group]) {
			[groups addObject:group];
		}
	}
	return groups;
}

static BOOL deleteKeychainItem(NSDictionary *item, id secClass) {
	NSMutableDictionary *query = [NSMutableDictionary dictionary];
	query[(id)kSecClass] = secClass;
	if (item[(id)kSecAttrAccessGroup]) {
		query[(id)kSecAttrAccessGroup] = item[(id)kSecAttrAccessGroup];
	}
	if (item[(id)kSecAttrService]) {
		query[(id)kSecAttrService] = item[(id)kSecAttrService];
	}
	if (item[(id)kSecAttrAccount]) {
		query[(id)kSecAttrAccount] = item[(id)kSecAttrAccount];
	}
	if (item[(id)kSecAttrLabel]) {
		query[(id)kSecAttrLabel] = item[(id)kSecAttrLabel];
	}
	if (item[(id)kSecAttrGeneric]) {
		query[(id)kSecAttrGeneric] = item[(id)kSecAttrGeneric];
	}
	if (item[(id)kSecAttrSynchronizable]) {
		query[(id)kSecAttrSynchronizable] = item[(id)kSecAttrSynchronizable];
	}
	OSStatus status = SecItemDelete((__bridge CFDictionaryRef)query);
	return (status == errSecSuccess || status == errSecItemNotFound);
}

static NSDictionary *performKeychainWipe(void) {
	NSArray<NSString *> *groups = facebookKeychainGroups();
	NSArray *classes = @[ (id)kSecClassGenericPassword,
						  (id)kSecClassInternetPassword,
						  (id)kSecClassKey,
						  (id)kSecClassCertificate,
						  (id)kSecClassIdentity ];

	NSInteger deletedCount = 0;
	for (id secClass in classes) {
		if (groups.count) {
			for (NSString *group in groups) {
				NSMutableDictionary *query = [NSMutableDictionary dictionary];
				query[(id)kSecClass] = secClass;
				query[(id)kSecReturnAttributes] = @YES;
				query[(id)kSecAttrAccessGroup] = group;
				query[(id)kSecAttrSynchronizable] = (id)kSecAttrSynchronizableAny;
				query[(id)kSecMatchLimit] = (id)kSecMatchLimitAll;

				CFTypeRef result = NULL;
				OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
				if (status == errSecSuccess && result) {
					NSArray *items = CFBridgingRelease(result);
					for (NSDictionary *item in items) {
						if (deleteKeychainItem(item, secClass)) {
							deletedCount += 1;
						}
					}
				} else if (result) {
					CFRelease(result);
				}
			}
		}

		NSMutableDictionary *query = [NSMutableDictionary dictionary];
		query[(id)kSecClass] = secClass;
		query[(id)kSecReturnAttributes] = @YES;
		query[(id)kSecAttrSynchronizable] = (id)kSecAttrSynchronizableAny;
		query[(id)kSecMatchLimit] = (id)kSecMatchLimitAll;

		CFTypeRef result = NULL;
		OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
		if (status != errSecSuccess || !result) {
			if (result) {
				CFRelease(result);
			}
			continue;
		}

		NSArray *items = CFBridgingRelease(result);
		for (NSDictionary *item in items) {
			if (!isFacebookKeychainItemWithGroups(item, groups)) {
				continue;
			}
			if (deleteKeychainItem(item, secClass)) {
				deletedCount += 1;
			}
		}
	}
	return @{ @"ok": @YES, @"deleted": @(deletedCount), @"groups": groups ?: @[], @"mode": (groups.count ? @"group+scan" : @"scan") };
}

static NSDictionary *performWipeAll(void) {
	NSDictionary *wipeResult = performWipe();
	if (![wipeResult[@"ok"] boolValue]) {
		return wipeResult;
	}
	NSDictionary *keychainResult = performKeychainWipe();
	if (![keychainResult[@"ok"] boolValue]) {
		return keychainResult;
	}
	NSMutableDictionary *payload = [wipeResult isKindOfClass:[NSDictionary class]] ? [wipeResult mutableCopy] : [NSMutableDictionary dictionary];
	payload[@"ok"] = @YES;
	payload[@"keychain_deleted"] = keychainResult[@"deleted"] ?: @0;
	return payload;
}

static NSDictionary *dumpPaths(void) {
	NSMutableDictionary *payload = [NSMutableDictionary dictionary];
	payload[@"bundle"] = appBundlePath() ?: @"";
	payload[@"data"] = appDataContainerPath() ?: @"";

	NSMutableArray *groups = [NSMutableArray array];
	NSArray<NSDictionary *> *specs = containerSpecs();
	for (NSDictionary *spec in specs) {
		NSString *type = spec[@"type"];
		if (![type isEqualToString:@"group"]) {
			continue;
		}
		NSString *identifier = spec[@"identifier"];
		NSString *path = appGroupContainerPath(identifier) ?: @"";
		[groups addObject:@{ @"identifier": identifier ?: @"", @"path": path ?: @"" }];
	}
	payload[@"groups"] = groups;

	NSMutableArray *plugins = [NSMutableArray array];
	for (NSString *pluginId in pluginBundleIdentifiers()) {
		NSString *path = pluginContainerPath(pluginId) ?: @"";
		[plugins addObject:@{ @"identifier": pluginId ?: @"", @"path": path ?: @"" }];
	}
	payload[@"plugins"] = plugins;
	return @{ @"ok": @YES, @"paths": payload };
}

static NSDictionary *deleteBackup(NSString *backupName) {
	if (!backupName.length) {
		return @{ @"ok": @NO, @"error": @"Missing backup name" };
	}
	NSString *backupPath = [kBackupRoot stringByAppendingPathComponent:backupName];
	NSFileManager *fm = [NSFileManager defaultManager];
	BOOL isDir = NO;
	if (![fm fileExistsAtPath:backupPath isDirectory:&isDir] || !isDir) {
		return @{ @"ok": @NO, @"error": @"Backup not found" };
	}
	NSError *error = nil;
	if (![fm removeItemAtPath:backupPath error:&error]) {
		return @{ @"ok": @NO, @"error": error.localizedDescription ?: @"Failed to delete backup" };
	}
	return @{ @"ok": @YES };
}

static NSData *jsonDataFromDictionary(NSDictionary *payload) {
	NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:NSJSONWritingPrettyPrinted error:nil];
	return data ?: [NSData dataWithBytes:"{}" length:2];
}

static NSData *httpResponse(NSString *status, NSString *contentType, NSData *body) {
	NSString *headers = [NSString stringWithFormat:@"HTTP/1.1 %@\r\nContent-Type: %@\r\nContent-Length: %lu\r\nConnection: close\r\n\r\n",
						 status ?: @"200 OK",
						 contentType ?: @"text/plain; charset=utf-8",
						 (unsigned long)body.length];
	NSMutableData *data = [NSMutableData data];
	[data appendData:[headers dataUsingEncoding:NSUTF8StringEncoding]];
	[data appendData:body ?: [NSData data]];
	return data;
}

static NSString *urlDecode(NSString *value) {
	return [value stringByRemovingPercentEncoding] ?: value;
}

static NSDictionary<NSString *, NSString *> *parseQueryParams(NSString *query) {
	NSMutableDictionary *params = [NSMutableDictionary dictionary];
	for (NSString *pair in [query componentsSeparatedByString:@"&"]) {
		if (!pair.length) {
			continue;
		}
		NSRange range = [pair rangeOfString:@"="];
		if (range.location == NSNotFound) {
			params[urlDecode(pair)] = @"";
			continue;
		}
		NSString *key = [pair substringToIndex:range.location];
		NSString *value = [pair substringFromIndex:range.location + 1];
		params[urlDecode(key)] = urlDecode(value);
	}
	return params;
}

static NSString *sonfbHtmlPage(void) {
	return @"<!doctype html>\n"
	"<html lang=\"en\">\n"
	"<head>\n"
	"<meta charset=\"utf-8\">\n"
	"<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n"
	"<title>SonFB Control</title>\n"
	"<style>\n"
	":root{--bg:#0f1115;--bg2:#131722;--card:#171a21;--card2:#1f2430;--accent:#4f9cf5;--accent2:#6dd3ff;--text:#e6e8ee;--muted:#8b92a6;--danger:#f35b5b;--ok:#40d89f;}\n"
	"*{box-sizing:border-box;}\n"
	"body{margin:0;font-family:-apple-system,BlinkMacSystemFont,\"Segoe UI\",Roboto,Helvetica,Arial,sans-serif;color:var(--text);"
	"background:radial-gradient(900px 500px at 10% -10%,#1a2a4a 0%,transparent 60%),"
	"radial-gradient(600px 400px at 100% 0%,#1a3a2a 0%,transparent 60%),"
	"linear-gradient(180deg,var(--bg),var(--bg2));}\n"
	".wrap{max-width:980px;margin:28px auto;padding:0 16px 40px;}\n"
	".card{background:linear-gradient(180deg,var(--card),var(--card2));border:1px solid #232a3a;border-radius:14px;padding:16px;margin-bottom:16px;box-shadow:0 12px 28px rgba(0,0,0,.35);}\n"
	"h1{margin:0 0 6px;font-size:22px;letter-spacing:.2px;}\n"
	".muted{color:var(--muted);font-size:13px;}\n"
	".row{display:flex;gap:10px;flex-wrap:wrap;align-items:center;}\n"
	".space{justify-content:space-between;}\n"
	".badge{display:inline-flex;align-items:center;gap:6px;padding:6px 10px;border-radius:999px;background:#111520;border:1px solid #2a3244;font-size:12px;color:var(--muted);} \n"
	".dot{width:8px;height:8px;border-radius:50%;background:var(--ok);box-shadow:0 0 8px rgba(64,216,159,.8);} \n"
	"button{background:linear-gradient(180deg,var(--accent),#3c7fe0);color:white;border:none;padding:10px 14px;border-radius:10px;cursor:pointer;font-weight:700;}\n"
	"button.secondary{background:#2a2f3a;}\n"
	"button.danger{background:var(--danger);} \n"
	"button:disabled{opacity:.6;cursor:not-allowed;} \n"
	"input{background:#0c0f14;color:var(--text);border:1px solid #2a2f3a;padding:10px;border-radius:10px;min-width:220px;}\n"
	"table{width:100%;border-collapse:collapse;margin-top:8px;}\n"
	"th,td{text-align:left;padding:10px;border-bottom:1px solid #262d3d;font-size:14px;} \n"
	"th{color:var(--muted);font-weight:600;} \n"
	"code{background:#0c0f14;padding:2px 6px;border-radius:6px;} \n"
	"pre{background:#0c0f14;padding:12px;border-radius:10px;overflow:auto;max-height:320px;} \n"
	".stack{display:flex;gap:10px;flex-direction:column;} \n"
	".grid{display:grid;gap:12px;grid-template-columns:1fr 1fr;} \n"
	"@media (max-width:780px){.grid{grid-template-columns:1fr;}}\n"
	".modal{position:fixed;inset:0;display:flex;align-items:center;justify-content:center;background:rgba(8,10,15,.7);backdrop-filter:blur(4px);z-index:30;} \n"
	".modal.hidden{display:none;} \n"
	".modal-card{background:linear-gradient(180deg,var(--card),var(--card2));border:1px solid #2a3244;border-radius:12px;padding:16px;min-width:260px;max-width:420px;box-shadow:0 18px 40px rgba(0,0,0,.45);} \n"
	".modal-title{font-weight:700;margin-bottom:6px;} \n"
	".modal-msg{color:var(--muted);font-size:14px;white-space:pre-wrap;} \n"
	".modal-actions{display:flex;gap:10px;justify-content:flex-end;margin-top:14px;} \n"
	".toast{position:fixed;right:16px;bottom:16px;background:#111520;border:1px solid #2a3244;color:var(--text);padding:10px 14px;border-radius:10px;box-shadow:0 10px 24px rgba(0,0,0,.35);opacity:0;transform:translateY(10px);transition:all .18s ease;z-index:40;} \n"
	".toast.show{opacity:1;transform:translateY(0);} \n"
	"</style>\n"
	"</head>\n"
	"<body>\n"
	"<div class=\"wrap\">\n"
	"<div class=\"card\"><div class=\"row space\"><div><h1>SonFB Control</h1><div class=\"muted\">Device: iPhone (local) | Port 9493</div></div><div class=\"badge\"><span class=\"dot\"></span>online</div></div></div>\n"
	"<div class=\"grid\">\n"
	"<div class=\"card\"><div class=\"stack\">\n"
	"<div class=\"row\"><button onclick=\"backup()\">Backup</button><input id=\"backupName\" placeholder=\"backup name (optional)\" />"
	"<button class=\"secondary\" onclick=\"backupWithName()\">Backup With Name</button></div>\n"
	"<div class=\"row\"><button class=\"secondary\" onclick=\"loadList()\">Refresh List</button><button class=\"secondary\" onclick=\"callApi('/api/paths')\">Paths</button>"
	"<button class=\"secondary\" onclick=\"checkCurrent()\">Check Current</button><button class=\"secondary\" onclick=\"confirmWipe()\">Wipe</button><button class=\"danger\" onclick=\"confirmWipeAll()\">Wipe All</button></div>\n"
	"<div class=\"muted\">Backup folder: <code>/var/mobile/Media/SonFBBackups</code></div>\n"
	"</div></div>\n"
	"<div class=\"card\"><div class=\"stack\"><div class=\"row\"><input id=\"restoreName\" placeholder=\"backup name to restore\" />"
	"<button onclick=\"restore()\">Restore</button><button class=\"secondary\" onclick=\"del()\">Delete</button></div>"
	"<div class=\"muted\">Tip: chon backup tu list ben duoi de restore nhanh.</div></div></div>\n"
	"</div>\n"
	"<div class=\"card\"><div class=\"row space\"><div><strong>Backups</strong> <span class=\"muted\" id=\"count\"></span></div>"
	"<button class=\"secondary\" onclick=\"loadList()\">Reload</button></div><div id=\"list\"></div></div>\n"
	"<div class=\"card\"><div class=\"muted\" style=\"margin-bottom:6px;\">Output</div><pre id=\"output\">Ready.</pre></div>\n"
	"<div id=\"modal\" class=\"modal hidden\"><div class=\"modal-card\"><div class=\"modal-title\">Confirm</div>"
	"<div id=\"modal-msg\" class=\"modal-msg\"></div><div class=\"modal-actions\">"
	"<button class=\"secondary\" id=\"modal-cancel\">Cancel</button><button class=\"danger\" id=\"modal-ok\">OK</button>"
	"</div></div></div>\n"
	"<div id=\"toast\" class=\"toast\"></div>\n"
	"</div>\n"
	"<script>\n"
	"const output=document.getElementById('output');const list=document.getElementById('list');const count=document.getElementById('count');\n"
	"function setBusy(b){document.querySelectorAll('button').forEach(btn=>btn.disabled=b);} \n"
	"function setOutput(t){output.textContent=t;} \n"
	"const modal=document.getElementById('modal');const modalMsg=document.getElementById('modal-msg');const modalOk=document.getElementById('modal-ok');const modalCancel=document.getElementById('modal-cancel');let modalHandler=null;\n"
	"function showConfirm(msg,onOk){modalMsg.textContent=msg||'';modal.classList.remove('hidden');modalHandler=onOk||null;} \n"
	"function hideConfirm(){modal.classList.add('hidden');modalHandler=null;} \n"
	"modalOk.onclick=function(){const fn=modalHandler;hideConfirm();if(fn)fn();};modalCancel.onclick=hideConfirm;modal.onclick=function(e){if(e.target===modal)hideConfirm();};\n"
	"const toast=document.getElementById('toast');let toastTimer=null;function showToast(msg){toast.textContent=msg||'';toast.classList.add('show');if(toastTimer)clearTimeout(toastTimer);toastTimer=setTimeout(function(){toast.classList.remove('show');},1800);} \n"
	"async function callApi(path){setBusy(true);try{const res=await fetch(path);const text=await res.text();setOutput(text);return text;}finally{setBusy(false);}} \n"
	"async function callApiJson(path){const text=await callApi(path);try{return JSON.parse(text);}catch(e){return null;}} \n"
	"async function backup(){await callApi('/api/backup');await loadList();} \n"
	"async function backupWithName(){const name=document.getElementById('backupName').value.trim();const url=name?`/api/backup?name=${encodeURIComponent(name)}`:'/api/backup';await callApi(url);await loadList();} \n"
	"async function restore(){const name=document.getElementById('restoreName').value.trim();if(!name)return;await callApi(`/api/restore?name=${encodeURIComponent(name)}`);} \n"
	"async function del(){const name=document.getElementById('restoreName').value.trim();if(!name)return;showConfirm('Delete backup '+name+'?',async function(){await callApi(`/api/delete?name=${encodeURIComponent(name)}`);await loadList();showToast('Deleted '+name);});} \n"
	"async function confirmWipe(){showConfirm('Wipe data container (no keychain)?',async function(){const data=await callApiJson('/api/wipe');if(data&&data.random_device){const name=data.random_device||'';const machine=data.random_machine||'';const label=machine?`${name} (${machine})`:name;showToast('Wiped data. Random: '+label);}else{showToast('Wiped data');}});} \n"
	"async function confirmWipeAll(){showConfirm('Wipe ALL data + keychain?',async function(){const data=await callApiJson('/api/wipeall');if(data&&data.random_device){const name=data.random_device||'';const machine=data.random_machine||'';const label=machine?`${name} (${machine})`:name;showToast('Wiped data + keychain. Random: '+label);}else{showToast('Wiped data + keychain');}});} \n"
	"async function checkCurrent(){const data=await callApiJson('/api/check-current?save=1');if(data&&data.saved){showToast('Saved: '+data.saved);} } \n"
	"async function checkBackup(name){const target=(name||'').trim() || document.getElementById('restoreName').value.trim();if(!target){showToast('Pick a backup to check');return;}const data=await callApiJson(`/api/check?name=${encodeURIComponent(target)}&save=1`);if(data&&data.saved){showToast('Saved: '+data.saved);} } \n"
	"function renderList(items){if(!Array.isArray(items)||items.length===0){list.innerHTML='<div class=\"muted\">No backups yet.</div>';count.textContent='';return;}count.textContent=`(${items.length})`;"
	"const rows=items.map(item=>{const name=item.name||'';const created=item.created_at||'';const size=item.size||'';const safe=encodeURIComponent(name);return '<tr><td><code>'+name+'</code></td><td class=\"muted\">'+created+'</td><td class=\"muted\">'+size+'</td><td>'"
	"+'<button class=\"secondary\" data-action=\"restore\" data-name=\"'+safe+'\">Restore</button> '"
	"+'<button class=\"secondary\" data-action=\"check\" data-name=\"'+safe+'\">Check</button> '"
	"+'<button class=\"secondary\" data-action=\"delete\" data-name=\"'+safe+'\">Delete</button></td></tr>';}).join('');"
	"list.innerHTML='<table><thead><tr><th>Name</th><th>Created</th><th>Size</th><th>Action</th></tr></thead><tbody>'+rows+'</tbody></table>';"
	"list.querySelectorAll('button[data-action=\"restore\"]').forEach(function(btn){btn.onclick=function(){quickRestore(decodeURIComponent(btn.dataset.name||''));};});"
	"list.querySelectorAll('button[data-action=\"check\"]').forEach(function(btn){btn.onclick=function(){checkBackup(decodeURIComponent(btn.dataset.name||''));};});"
	"list.querySelectorAll('button[data-action=\"delete\"]').forEach(function(btn){btn.onclick=function(){quickDelete(decodeURIComponent(btn.dataset.name||''));};});};\n"
	"async function loadList(){try{const text=await callApi('/api/list');const data=JSON.parse(text);renderList(data.backups||[]);}catch(e){list.innerHTML='<div class=\"muted\">Failed to load list.</div>';}} \n"
	"async function quickRestore(name){document.getElementById('restoreName').value=name;await restore();} \n"
	"async function quickDelete(name){document.getElementById('restoreName').value=name;await del();} \n"
	"loadList();\n"
	"</script>\n"
	"</body>\n"
	"</html>\n";
}

static int runHttpServer(uint16_t port) {
	int serverFd = socket(AF_INET, SOCK_STREAM, 0);
	if (serverFd < 0) {
		return 1;
	}
	int yes = 1;
	setsockopt(serverFd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));

	struct sockaddr_in addr;
	memset(&addr, 0, sizeof(addr));
	addr.sin_family = AF_INET;
	addr.sin_addr.s_addr = htonl(INADDR_ANY);
	addr.sin_port = htons(port);
	if (bind(serverFd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
		close(serverFd);
		return 2;
	}
	if (listen(serverFd, 16) != 0) {
		close(serverFd);
		return 3;
	}

	while (1) {
		int client = accept(serverFd, NULL, NULL);
		if (client < 0) {
			continue;
		}
		@autoreleasepool {
			NSData *response = nil;
			@try {
				char buffer[65536];
				ssize_t len = recv(client, buffer, sizeof(buffer) - 1, 0);
				if (len <= 0) {
					close(client);
					continue;
				}
				buffer[len] = '\0';
				NSString *req = [[NSString alloc] initWithBytes:buffer length:(NSUInteger)len encoding:NSUTF8StringEncoding];
				if (!req.length) {
					close(client);
					continue;
				}
				NSArray *lines = [req componentsSeparatedByString:@"\r\n"];
				NSString *first = lines.count ? lines[0] : @"";
				NSArray *parts = [first componentsSeparatedByString:@" "];
				NSString *method = parts.count > 0 ? parts[0] : @"";
				NSString *target = parts.count > 1 ? parts[1] : @"/";
				NSString *path = target;
				NSString *query = @"";
				NSRange qrange = [target rangeOfString:@"?"];
				if (qrange.location != NSNotFound) {
					path = [target substringToIndex:qrange.location];
					query = [target substringFromIndex:qrange.location + 1];
				}
				NSDictionary *params = parseQueryParams(query);

				if (![method isEqualToString:@"GET"]) {
					response = httpResponse(@"405 Method Not Allowed", @"application/json; charset=utf-8",
										   jsonDataFromDictionary(@{ @"ok": @NO, @"error": @"Method not allowed" }));
				} else if ([path isEqualToString:@"/"]) {
					NSString *html = sonfbHtmlPage();
					response = httpResponse(@"200 OK", @"text/html; charset=utf-8", [html dataUsingEncoding:NSUTF8StringEncoding]);
				} else if ([path isEqualToString:@"/api/list"]) {
					NSString *out = runCommandAndCaptureOutput(@[@"/usr/local/bin/sonfbctl", @"list"], nil);
					NSData *body = out.length ? [out dataUsingEncoding:NSUTF8StringEncoding] : jsonDataFromDictionary(@{ @"ok": @NO, @"error": @"List failed" });
					response = httpResponse(@"200 OK", @"application/json; charset=utf-8", body);
				} else if ([path isEqualToString:@"/api/backup"]) {
					NSString *name = params[@"name"] ?: @"";
					response = httpResponse(@"200 OK", @"application/json; charset=utf-8", jsonDataFromDictionary(performBackup(name)));
				} else if ([path isEqualToString:@"/api/restore"]) {
					NSString *name = params[@"name"] ?: @"";
					if (!name.length) {
						response = httpResponse(@"400 Bad Request", @"application/json; charset=utf-8",
											   jsonDataFromDictionary(@{ @"ok": @NO, @"error": @"Missing name" }));
					} else {
						response = httpResponse(@"200 OK", @"application/json; charset=utf-8", jsonDataFromDictionary(performRestore(name)));
					}
				} else if ([path isEqualToString:@"/api/delete"]) {
					NSString *name = params[@"name"] ?: @"";
					if (!name.length) {
						response = httpResponse(@"400 Bad Request", @"application/json; charset=utf-8",
											   jsonDataFromDictionary(@{ @"ok": @NO, @"error": @"Missing name" }));
					} else {
						response = httpResponse(@"200 OK", @"application/json; charset=utf-8", jsonDataFromDictionary(deleteBackup(name)));
					}
				} else if ([path isEqualToString:@"/api/check"]) {
					NSString *name = params[@"name"] ?: @"";
					if (!name.length) {
						response = httpResponse(@"400 Bad Request", @"application/json; charset=utf-8",
											   jsonDataFromDictionary(@{ @"ok": @NO, @"error": @"Missing name" }));
					} else {
						NSString *out = runCommandAndCaptureOutput(@[@"/usr/local/bin/sonfbctl", @"check", name], nil);
						NSData *body = out.length ? [out dataUsingEncoding:NSUTF8StringEncoding] : jsonDataFromDictionary(@{ @"ok": @NO, @"error": @"Check failed" });
						response = httpResponse(@"200 OK", @"application/json; charset=utf-8", body);
					}
				} else if ([path isEqualToString:@"/api/check-current"]) {
					NSString *out = runCommandAndCaptureOutput(@[@"/usr/local/bin/sonfbctl", @"check-current"], nil);
					NSData *body = out.length ? [out dataUsingEncoding:NSUTF8StringEncoding] : jsonDataFromDictionary(@{ @"ok": @NO, @"error": @"Check failed" });
					response = httpResponse(@"200 OK", @"application/json; charset=utf-8", body);
				} else if ([path isEqualToString:@"/api/wipe"]) {
					response = httpResponse(@"200 OK", @"application/json; charset=utf-8", jsonDataFromDictionary(performWipe()));
				} else if ([path isEqualToString:@"/api/wipeall"]) {
					response = httpResponse(@"200 OK", @"application/json; charset=utf-8", jsonDataFromDictionary(performWipeAll()));
				} else if ([path isEqualToString:@"/api/paths"]) {
					response = httpResponse(@"200 OK", @"application/json; charset=utf-8", jsonDataFromDictionary(dumpPaths()));
				} else {
					response = httpResponse(@"404 Not Found", @"application/json; charset=utf-8",
										   jsonDataFromDictionary(@{ @"ok": @NO, @"error": @"Not found" }));
				}
			} @catch (NSException *exception) {
				NSString *reason = exception.reason ?: @"Unknown";
				response = httpResponse(@"500 Internal Server Error", @"application/json; charset=utf-8",
										jsonDataFromDictionary(@{ @"ok": @NO, @"error": @"Exception", @"reason": reason }));
			}

			if (response) {
				send(client, response.bytes, response.length, 0);
			}
			close(client);
		}
	}
	return 0;
}

// ============= ĐỌC BINARY COOKIES FILE =============
static NSDictionary *readBinaryCookies(NSString *cookiesPath) {
	if (![[NSFileManager defaultManager] fileExistsAtPath:cookiesPath]) {
		return nil;
	}
	
	// Binary cookies format rất phức tạp, nên ta dùng NSHTTPCookieStorage API
	// Nhưng API đó không cho phép đọc từ file tùy ý
	// Workaround: Copy file vào shared container và đọc
	
	NSMutableDictionary *result = [NSMutableDictionary dictionary];
	NSData *data = [NSData dataWithContentsOfFile:cookiesPath];
	if (!data || data.length < 4) {
		return nil;
	}
	
	// Simple parser cho binary cookies - chỉ tìm text strings
	NSString *dataString = [[NSString alloc] initWithData:data encoding:NSASCIIStringEncoding];
	if (!dataString) {
		// Thử scan cho các pattern cookie names
		const char *bytes = data.bytes;
		NSUInteger len = data.length;
		
		// Tìm "c_user", "xs", "fr", "datr" trong binary
		NSArray *targetCookies = @[@"c_user", @"xs", @"fr", @"datr", @"sb"];
		for (NSString *cookieName in targetCookies) {
			const char *nameBytes = [cookieName UTF8String];
			size_t nameLen = strlen(nameBytes);
			
			for (NSUInteger i = 0; i < len - nameLen - 100; i++) {
				if (memcmp(bytes + i, nameBytes, nameLen) == 0) {
					// Tìm thấy cookie name, tìm value (thường nằm sau ~20-50 bytes)
					for (NSUInteger j = i + nameLen; j < MIN(i + nameLen + 200, len - 10); j++) {
						// Value thường là alphanumeric string
						if (isalnum(bytes[j]) || bytes[j] == '_' || bytes[j] == '-') {
							// Bắt đầu của value
							NSUInteger valueStart = j;
							NSUInteger valueEnd = j;
							while (valueEnd < len && (isalnum(bytes[valueEnd]) || 
													bytes[valueEnd] == '_' || 
													bytes[valueEnd] == '-' ||
													bytes[valueEnd] == '.')) {
								valueEnd++;
							}
							
							NSUInteger valueLen = valueEnd - valueStart;
							if (valueLen >= 5 && valueLen < 500) {  // Reasonable cookie value length
								NSData *valueData = [NSData dataWithBytes:bytes + valueStart length:valueLen];
								NSString *value = [[NSString alloc] initWithData:valueData encoding:NSUTF8StringEncoding];
								if (value && value.length > 0) {
									result[cookieName] = value;
									break;  // Found value for this cookie
								}
							}
						}
					}
				}
			}
		}
	}
	
	return result.count > 0 ? result : nil;
}

// ============= ĐỌC ACCOUNT INFO TỪ BACKUP =============
static NSDictionary *extractAccountInfoFromBackup(NSString *backupName) {
	if (!backupName.length) {
		return @{@"ok": @NO, @"error": @"Backup name required"};
	}
	
	NSString *backupPath = [kBackupRoot stringByAppendingPathComponent:backupName];
	
	if (![[NSFileManager defaultManager] fileExistsAtPath:backupPath]) {
		return @{@"ok": @NO, @"error": @"Backup not found"};
	}
	
	// Đọc cookies từ backup
	NSString *cookiesBackupPath = [backupPath stringByAppendingPathComponent:@"cookies.json"];
	NSString *tokenBackupPath = [backupPath stringByAppendingPathComponent:@"token.json"];
	
	NSMutableArray *allItems = [NSMutableArray array];
	NSString *userId = nil;
	NSString *cookieString = nil;
	NSString *accessToken = nil;
	
	// Đọc cookies.json
	if ([[NSFileManager defaultManager] fileExistsAtPath:cookiesBackupPath]) {
		NSData *cookieData = [NSData dataWithContentsOfFile:cookiesBackupPath];
		if (cookieData) {
			NSArray *cookies = [NSJSONSerialization JSONObjectWithData:cookieData options:0 error:nil];
			if ([cookies isKindOfClass:[NSArray class]]) {
				NSMutableArray *cookiePairs = [NSMutableArray array];
				for (NSDictionary *cookie in cookies) {
					NSString *name = cookie[@"name"];
					NSString *value = cookie[@"value"];
					if (name && value) {
						[cookiePairs addObject:[NSString stringWithFormat:@"%@=%@", name, value]];
						
						// Lấy user ID từ c_user
						if ([name isEqualToString:@"c_user"]) {
							userId = value;
						}
					}
				}
				if (cookiePairs.count > 0) {
					cookieString = [cookiePairs componentsJoinedByString:@"; "];
				}
				[allItems addObject:@{
					@"source": @"backup_cookies",
					@"count": @(cookies.count)
				}];
			}
		}
	}
	
	// Đọc token.json
	if ([[NSFileManager defaultManager] fileExistsAtPath:tokenBackupPath]) {
		NSData *tokenData = [NSData dataWithContentsOfFile:tokenBackupPath];
		if (tokenData) {
			NSArray *items = [NSJSONSerialization JSONObjectWithData:tokenData options:0 error:nil];
			if ([items isKindOfClass:[NSArray class]]) {
				for (NSDictionary *item in items) {
					NSString *account = item[@"account"];
					NSString *value = item[@"value"];
					
					// Tìm token
					if (value && [value hasPrefix:@"EAAA"] && value.length > 50 && !accessToken) {
						accessToken = value;
					}
					
					// Tìm user ID từ account
					if (!userId && account && account.length >= 10 && account.length <= 20) {
						NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
						if ([account rangeOfCharacterFromSet:nonDigits].location == NSNotFound) {
							userId = account;
						}
					}
				}
				[allItems addObject:@{
					@"source": @"backup_tokens",
					@"count": @(items.count)
				}];
			}
		}
	}
	
	// Format output
	NSMutableDictionary *result = [NSMutableDictionary dictionary];
	result[@"ok"] = @YES;
	result[@"backup_name"] = backupName;
	
	if (userId) {
		result[@"user_id"] = userId;
	} else {
		result[@"user_id"] = @"Not found";
	}
	
	if (cookieString) {
		result[@"cookie"] = cookieString;
	} else {
		result[@"cookie"] = @"Cookie not found";
	}
	
	if (accessToken) {
		result[@"token"] = accessToken;
	} else {
		result[@"token"] = @"Token not found";
	}
	
	result[@"password"] = @"Not stored in backup";
	
	// Format đẹp
	NSMutableString *formatted = [NSMutableString string];
	[formatted appendFormat:@"\n========== BACKUP: %@ ==========\n", backupName];
	[formatted appendFormat:@"📱 User ID: %@\n", userId ?: @"Not found"];
	[formatted appendFormat:@"🔑 Password: %@\n", @"Not stored in backup"];
	[formatted appendFormat:@"🍪 Cookie: %@\n", cookieString ?: @"Not found"];
	[formatted appendFormat:@"🎫 Token: %@\n", accessToken ?: @"Not found"];
	[formatted appendString:@"===========================================\n"];
	
	result[@"formatted"] = formatted;
	result[@"debug_items"] = allItems;
	
	return result;
}

static NSDictionary *extractAccountInfo(void) {
	NSMutableArray *allItems = [NSMutableArray array];
	NSString *userId = nil;
	NSString *password = nil;
	NSString *cookieString = nil;
	NSString *accessToken = nil;

	// ============= 0. ĐỌC TỪ FILE (được tạo bởi Tweak bên trong Facebook app) =============
	NSString *dataPath = appDataContainerPath();
	if (dataPath.length) {
		// Đọc từ tweak export (nếu có)
		NSString *accountInfoPath = [dataPath stringByAppendingPathComponent:@"Library/Caches/SonFB/account_info.json"];
		if ([[NSFileManager defaultManager] fileExistsAtPath:accountInfoPath]) {
			NSData *jsonData = [NSData dataWithContentsOfFile:accountInfoPath];
			if (jsonData) {
				NSDictionary *tweakData = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:nil];
				if (tweakData) {
					// Lấy dữ liệu từ tweak
					if (tweakData[@"user_id"]) userId = tweakData[@"user_id"];
					if (tweakData[@"password"]) password = tweakData[@"password"];
					if (tweakData[@"cookie"]) cookieString = tweakData[@"cookie"];
					if (tweakData[@"token"]) accessToken = tweakData[@"token"];
					
					[allItems addObject:@{
						@"source": @"tweak_file",
						@"has_cookie": @(cookieString != nil),
						@"has_token": @(accessToken != nil),
						@"has_password": @(password != nil),
						@"has_user_id": @(userId != nil)
					}];
				}
			}
		}
		
		// ĐỌC BINARY COOKIES FILE (QUAN TRỌNG!)
		NSString *cookiesPath = [dataPath stringByAppendingPathComponent:@"Library/Cookies/Cookies.binarycookies"];
		NSDictionary *cookies = readBinaryCookies(cookiesPath);
		if (cookies && !cookieString) {
			NSMutableArray *cookiePairs = [NSMutableArray array];
			if (cookies[@"c_user"]) {
				userId = cookies[@"c_user"];
				[cookiePairs addObject:[NSString stringWithFormat:@"c_user=%@", cookies[@"c_user"]]];
			}
			if (cookies[@"xs"]) {
				[cookiePairs addObject:[NSString stringWithFormat:@"xs=%@", cookies[@"xs"]]];
			}
			if (cookies[@"fr"]) {
				[cookiePairs addObject:[NSString stringWithFormat:@"fr=%@", cookies[@"fr"]]];
			}
			if (cookies[@"datr"]) {
				[cookiePairs addObject:[NSString stringWithFormat:@"datr=%@", cookies[@"datr"]]];
			}
			if (cookies[@"sb"]) {
				[cookiePairs addObject:[NSString stringWithFormat:@"sb=%@", cookies[@"sb"]]];
			}
			
			if (cookiePairs.count > 0) {
				cookieString = [cookiePairs componentsJoinedByString:@"; "];
				[allItems addObject:@{
					@"source": @"binary_cookies_file",
					@"cookie_count": @(cookies.count),
					@"cookies": cookies
				}];
			}
		}
		
		// ĐỌC PREFERENCES (tìm user ID)
		NSString *prefsPath = [dataPath stringByAppendingPathComponent:@"Library/Preferences/com.facebook.Facebook.plist"];
		if ([[NSFileManager defaultManager] fileExistsAtPath:prefsPath] && !userId) {
			NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:prefsPath];
			if (prefs) {
				// Tìm user ID trong preferences
				for (NSString *key in prefs.allKeys) {
					id val = prefs[key];
					NSString *valString = nil;
					
					if ([val isKindOfClass:[NSString class]]) {
						valString = val;
					} else if ([val isKindOfClass:[NSNumber class]]) {
						valString = [val stringValue];
					}
					
					if (valString && valString.length >= 10 && valString.length <= 20) {
						NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
						if ([valString rangeOfCharacterFromSet:nonDigits].location == NSNotFound) {
							userId = valString;
							[allItems addObject:@{
								@"source": @"preferences",
								@"key": key,
								@"user_id": userId
							}];
							break;
						}
					}
				}
			}
		}
	}

	// ============= 1. EXTRACT COOKIES từ NSHTTPCookieStorage (fallback) =============
	@try {
		NSHTTPCookieStorage *cookieStorage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
		NSArray *allCookies = [cookieStorage cookies];
		NSMutableArray *fbCookies = [NSMutableArray array];
		
		for (NSHTTPCookie *cookie in allCookies) {
			NSString *domain = cookie.domain;
			if ([domain containsString:@"facebook.com"] || [domain containsString:@"fb.com"]) {
				[fbCookies addObject:[NSString stringWithFormat:@"%@=%@", cookie.name, cookie.value]];
				
				// Lấy user ID từ c_user cookie
				if ([cookie.name isEqualToString:@"c_user"] && !userId) {
					userId = cookie.value;
				}
			}
		}
		
		if (fbCookies.count > 0) {
			cookieString = [fbCookies componentsJoinedByString:@"; "];
		}
	} @catch (NSException *exception) {
		// Ignore cookie extraction errors
	}

	// ============= 2. EXTRACT TOKEN từ Keychain (theo cách FBTokenExtract) =============
	NSArray<NSString *> *targetServices = @[
		@"com.facebook.graph",           // QUAN TRỌNG NHẤT - chứa access token
		@"com.facebook.accountstatus",
		@"com.facebook.tim",
		@"com.facebook.account.zmshimmed",
		@"facebook.activeaccount"
	];
	
	for (NSString *serviceName in targetServices) {
		NSMutableDictionary *query = [NSMutableDictionary dictionary];
		query[(id)kSecClass] = (id)kSecClassGenericPassword;
		query[(id)kSecAttrService] = serviceName;
		query[(id)kSecReturnAttributes] = @YES;
		query[(id)kSecReturnData] = @YES;
		query[(id)kSecAttrSynchronizable] = (id)kSecAttrSynchronizableAny;
		query[(id)kSecMatchLimit] = (id)kSecMatchLimitAll;

		CFTypeRef result = NULL;
		OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
		
		if (status == errSecSuccess && result) {
			NSArray *items = CFBridgingRelease(result);
			
			for (NSDictionary *item in items) {
				NSData *valueData = item[(id)kSecValueData];
				id accountObj = item[(id)kSecAttrAccount];
				NSString *account = nil;
				
				// Decode account (có thể là NSData hoặc NSString)
				if ([accountObj isKindOfClass:[NSString class]]) {
					account = accountObj;
				} else if ([accountObj isKindOfClass:[NSData class]]) {
					account = [[NSString alloc] initWithData:accountObj encoding:NSUTF8StringEncoding];
				}
				
				// Decode value
				NSString *value = nil;
				if ([valueData isKindOfClass:[NSData class]] && valueData.length > 0) {
					value = [[NSString alloc] initWithData:valueData encoding:NSUTF8StringEncoding];
					if (!value) {
						value = [[NSString alloc] initWithData:valueData encoding:NSASCIIStringEncoding];
					}
				}
				
				// Tìm token (bắt đầu bằng EAAA)
				if (value && [value hasPrefix:@"EAAA"] && value.length > 50) {
					accessToken = value;
					
					// Nếu chưa có userId từ cookie, lấy từ account
					if (!userId && account) {
						NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
						if ([account rangeOfCharacterFromSet:nonDigits].location == NSNotFound && account.length >= 10) {
							userId = account;
						}
					}
				}
				
				// Lưu lại để debug
				[allItems addObject:@{
					@"service": serviceName ?: @"",
					@"account": account ?: @"",
					@"value_length": @(valueData.length),
					@"value_prefix": value ? [value substringToIndex:MIN(20, value.length)] : @""
				}];
			}
		}
	}

	// ============= 3. QUERY WIDE KEYCHAIN (fallback) =============
	if (!accessToken) {
		NSArray<NSString *> *groups = facebookKeychainGroups();
		NSArray *keychainClasses = @[ (id)kSecClassGenericPassword, (id)kSecClassInternetPassword ];
		
		for (id secClass in keychainClasses) {
			NSMutableDictionary *query = [NSMutableDictionary dictionary];
			query[(id)kSecClass] = secClass;
			query[(id)kSecReturnAttributes] = @YES;
			query[(id)kSecReturnData] = @YES;
			query[(id)kSecAttrSynchronizable] = (id)kSecAttrSynchronizableAny;
			query[(id)kSecMatchLimit] = (id)kSecMatchLimitAll;

			CFTypeRef result = NULL;
			OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
			if (status != errSecSuccess || !result) {
				if (result) CFRelease(result);
				continue;
			}
			
			NSArray *items = CFBridgingRelease(result);
			for (NSDictionary *item in items) {
				if (!isFacebookKeychainItemWithGroups(item, groups)) {
					continue;
				}
				
				id accountObj = item[(id)kSecAttrAccount];
				NSString *service = item[(id)kSecAttrService];
				NSData *valueData = item[(id)kSecValueData];
				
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
				// Tìm token
				if (value && [value hasPrefix:@"EAAA"] && value.length > 50 && !accessToken) {
					accessToken = value;
				}
				
				// Tìm password
				if (service && [service containsString:@"password"] && value && !password) {
					password = value;
				}
				
				// Tìm userId từ account nếu chưa có
				if (!userId && account) {
					NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
					if ([account rangeOfCharacterFromSet:nonDigits].location == NSNotFound && account.length >= 10) {
						userId = account;
					}
				}
				
				// Lưu để debug
				[allItems addObject:@{
					@"service": service ?: @"",
					@"account": account ?: @"",
					@"value_length": @(valueData.length),
					@"class": NSStringFromClass([secClass class])
				}];
			}
		}
	}

	// ============= 4. TÌM THÊM TRONG PREFERENCES =============
	NSMutableDictionary *prefsInfo = [NSMutableDictionary dictionary];
	
	if (dataPath.length) {
		NSString *prefsPath = [dataPath stringByAppendingPathComponent:@"Library/Preferences/com.facebook.Facebook.plist"];
		if ([[NSFileManager defaultManager] fileExistsAtPath:prefsPath]) {
			NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:prefsPath];
			if (prefs) {
				// Tìm user ID trong preferences
				for (NSString *key in prefs.allKeys) {
					id val = prefs[key];
					NSString *valString = nil;
					
					if ([val isKindOfClass:[NSString class]]) {
						valString = val;
					} else if ([val isKindOfClass:[NSNumber class]]) {
						valString = [val stringValue];
					}
					
					// Tìm key chứa "user" hoặc "id" và value là số
					if (valString && !userId) {
						if (([key containsString:@"user"] || [key containsString:@"User"] || 
							 [key containsString:@"ID"] || [key containsString:@"id"]) &&
							valString.length >= 10) {
							NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
							if ([valString rangeOfCharacterFromSet:nonDigits].location == NSNotFound) {
								userId = valString;
								prefsInfo[@"user_id_key"] = key;
							}
						}
					}
				}
			}
		}
	}

	// ============= 5. FORMAT OUTPUT (giống FBTokenExtract) =============
	NSMutableDictionary *result = [NSMutableDictionary dictionary];
	result[@"ok"] = @YES;
	
	// Format chính: "ID | Cookie | Token"
	if (userId) {
		result[@"user_id"] = userId;
	}
	
	if (cookieString) {
		result[@"cookie"] = cookieString;
	} else {
		result[@"cookie"] = @"Cookie not found";
	}
	
	if (accessToken) {
		result[@"token"] = accessToken;
	} else {
		result[@"token"] = @"Token not found";
	}
	
	if (password) {
		result[@"password"] = password;
	}
	
	// Format đẹp để hiển thị (giống FBTokenExtract output)
	NSMutableString *formatted = [NSMutableString string];
	[formatted appendString:@"\n========== FACEBOOK ACCOUNT INFO ==========\n"];
	[formatted appendFormat:@"📱 User ID: %@\n", userId ?: @"Not found"];
	[formatted appendFormat:@"🔑 Password: %@\n", password ?: @"Not found"];
	[formatted appendFormat:@"🍪 Cookie: %@\n", cookieString ?: @"Not found"];
	[formatted appendFormat:@"🎫 Token: %@\n", accessToken ?: @"Not found"];
	[formatted appendString:@"===========================================\n"];
	
	result[@"formatted"] = formatted;
	result[@"debug_items"] = allItems; // Để debug
	result[@"prefs_info"] = prefsInfo;
	
	return result;
}

static void printJSON(NSDictionary *payload) {
	NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:NSJSONWritingPrettyPrinted error:nil];
	if (!data) {
		return;
	}
	fwrite(data.bytes, 1, data.length, stdout);
	fwrite("\n", 1, 1, stdout);
}

int main(int argc, char *argv[], char *envp[]) {
	@autoreleasepool {
		if (argc < 2) {
			printJSON(@{ @"ok": @NO, @"error": @"Usage: sonfbctl <list|backup [name]|restore|wipe|wipeall|wipe-keychain|info|paths|find-email|find-email-deep|delete|check [name]|check-current|serve [port]>" });
			return 1;
		}
		NSString *command = [NSString stringWithUTF8String:argv[1]];
		NSDictionary *result = nil;
		if ([command isEqualToString:@"list"]) {
			result = listBackups();
		} else if ([command isEqualToString:@"backup"]) {
			NSString *name = argc >= 3 ? [NSString stringWithUTF8String:argv[2]] : @"";
			result = performBackup(name);
		} else if ([command isEqualToString:@"restore"]) {
			NSString *name = argc >= 3 ? [NSString stringWithUTF8String:argv[2]] : @"";
			result = performRestore(name);
		} else if ([command isEqualToString:@"wipe"]) {
			result = performWipe();
		} else if ([command isEqualToString:@"wipeall"]) {
			result = performWipeAll();
		} else if ([command isEqualToString:@"wipe-keychain"]) {
			result = performKeychainWipe();
		} else if ([command isEqualToString:@"info"]) {
			NSString *backupName = argc >= 3 ? [NSString stringWithUTF8String:argv[2]] : nil;
			if (backupName && backupName.length > 0) {
				// Xem info của backup cụ thể
				result = extractAccountInfoFromBackup(backupName);
			} else {
				// Xem info hiện tại của Facebook app
				result = extractAccountInfo();
			}
		} else if ([command isEqualToString:@"paths"]) {
			result = dumpPaths();
		} else if ([command isEqualToString:@"find-email"]) {
			NSString *value = argc >= 3 ? [NSString stringWithUTF8String:argv[2]] : @"";
			result = findStringInContainers(value);
		} else if ([command isEqualToString:@"find-email-deep"]) {
			NSString *value = argc >= 3 ? [NSString stringWithUTF8String:argv[2]] : @"";
			result = findStringDeep(value);
		} else if ([command isEqualToString:@"delete"]) {
			NSString *name = argc >= 3 ? [NSString stringWithUTF8String:argv[2]] : @"";
			result = deleteBackup(name);
		} else if ([command isEqualToString:@"check"]) {
			NSString *name = argc >= 3 ? [NSString stringWithUTF8String:argv[2]] : @"";
			result = checkBackup(name, YES);
		} else if ([command isEqualToString:@"check-current"]) {
			result = checkCurrent(YES);
		} else if ([command isEqualToString:@"serve"]) {
			uint16_t port = 9493;
			if (argc >= 3) {
				int parsed = atoi(argv[2]);
				if (parsed > 0 && parsed < 65536) {
					port = (uint16_t)parsed;
				}
			}
			return runHttpServer(port);
		} else {
			result = @{ @"ok": @NO, @"error": @"Unknown command" };
		}
		printJSON(result);
		return [result[@"ok"] boolValue] ? 0 : 1;
	}
}
