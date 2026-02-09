#import "XXSonInfoViewController.h"

static NSString *const kPrefsPath = @"/var/mobile/Library/Preferences/com.khumlong.sonfb.plist";
static NSString *const kDefaultDeviceName = @"iPhone 14 Pro Max";
static NSString *const kDefaultMachine = @"iPhone15,3";

typedef NS_ENUM(NSInteger, SonInfoSection) {
	SonInfoSectionTweak = 0,
	SonInfoSectionDevices = 1,
	SonInfoSectionFacebook = 2,
	SonInfoSectionCount = 3
};

@interface XXSonInfoViewController ()
@property (nonatomic, strong) NSArray<NSDictionary *> *deviceProfiles;
@property (nonatomic, assign) BOOL tweakEnabled;
@property (nonatomic, assign) BOOL spoofEnabled;
@property (nonatomic, assign) BOOL autoFBVersionEnabled;
@property (nonatomic, assign) BOOL verboseLogsEnabled;
@property (nonatomic, copy) NSString *selectedDeviceName;
@property (nonatomic, copy) NSString *selectedMachine;
@property (nonatomic, copy) NSString *fbVersion;
@property (nonatomic, copy) NSString *fbBuild;
@property (nonatomic, copy) NSString *fbAppVersion;
@property (nonatomic, copy) NSString *spoofedFBVersion;
@property (nonatomic, copy) NSString *fbLastCheckText;
@end

@implementation XXSonInfoViewController

- (instancetype)init {
	return [super initWithStyle:UITableViewStyleGrouped];
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.title = @"SonInfo";
	self.deviceProfiles = [self buildDeviceProfiles];
	[self loadPrefs];
	[self loadFacebookInfo];
}

- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	[self loadPrefs];
	[self loadFacebookInfo];
	[self.tableView reloadData];
}

#pragma mark - Data

- (NSArray<NSDictionary *> *)buildDeviceProfiles {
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
		@{ @"name": @"iPhone 14 Pro Max", @"machine": kDefaultMachine },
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

- (void)loadPrefs {
	NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:kPrefsPath];
	if (![prefs isKindOfClass:[NSDictionary class]]) {
		self.tweakEnabled = NO;
		self.spoofEnabled = NO;
		self.autoFBVersionEnabled = YES;
		self.verboseLogsEnabled = NO;
		self.selectedDeviceName = kDefaultDeviceName;
		self.selectedMachine = kDefaultMachine;
		self.spoofedFBVersion = @"";
		self.fbLastCheckText = @"Never";
		return;
	}

	NSNumber *tweakEnabled = prefs[@"TweakEnabled"];
	NSNumber *spoofEnabled = prefs[@"SpoofDeviceEnabled"];
	self.tweakEnabled = [tweakEnabled isKindOfClass:[NSNumber class]] ? tweakEnabled.boolValue : NO;
	self.spoofEnabled = [spoofEnabled isKindOfClass:[NSNumber class]] ? spoofEnabled.boolValue : NO;
	NSNumber *autoFB = prefs[@"SpoofFBVersionAuto"];
	self.autoFBVersionEnabled = [autoFB isKindOfClass:[NSNumber class]] ? autoFB.boolValue : YES;
	NSNumber *verbose = prefs[@"VerboseLogs"];
	self.verboseLogsEnabled = [verbose isKindOfClass:[NSNumber class]] ? verbose.boolValue : NO;

	NSString *deviceName = prefs[@"SpoofDeviceName"];
	NSString *machine = prefs[@"SpoofMachine"];
	self.selectedDeviceName = ([deviceName isKindOfClass:[NSString class]] && deviceName.length) ? deviceName : kDefaultDeviceName;
	self.selectedMachine = ([machine isKindOfClass:[NSString class]] && machine.length) ? machine : kDefaultMachine;
	NSString *spoofed = prefs[@"SpoofFBVersion"];
	self.spoofedFBVersion = ([spoofed isKindOfClass:[NSString class]] && spoofed.length) ? spoofed : @"";
	id lastCheck = prefs[@"SpoofFBVersionLastCheck"];
	NSTimeInterval ts = 0;
	if ([lastCheck isKindOfClass:[NSNumber class]]) {
		ts = [lastCheck doubleValue];
	} else if ([lastCheck isKindOfClass:[NSString class]]) {
		ts = [lastCheck doubleValue];
	}
	self.fbLastCheckText = [self formattedDateFromTimestamp:ts];
}

- (void)savePrefs {
	NSMutableDictionary *prefs = [[NSDictionary dictionaryWithContentsOfFile:kPrefsPath] mutableCopy];
	if (![prefs isKindOfClass:[NSMutableDictionary class]]) {
		prefs = [NSMutableDictionary dictionary];
	}
	prefs[@"TweakEnabled"] = @(self.tweakEnabled);
	prefs[@"SpoofDeviceEnabled"] = @(self.spoofEnabled);
	prefs[@"SpoofFBVersionAuto"] = @(self.autoFBVersionEnabled);
	prefs[@"VerboseLogs"] = @(self.verboseLogsEnabled);
	if (self.selectedDeviceName.length) {
		prefs[@"SpoofDeviceName"] = self.selectedDeviceName;
	}
	if (self.selectedMachine.length) {
		prefs[@"SpoofMachine"] = self.selectedMachine;
	}
	[prefs writeToFile:kPrefsPath atomically:YES];
}

- (void)loadFacebookInfo {
	NSDictionary *info = [self facebookInfoFromDisk];
	if (![info isKindOfClass:[NSDictionary class]]) {
		self.fbVersion = @"Not installed";
		self.fbBuild = @"";
		self.fbAppVersion = @"";
		return;
	}
	self.fbVersion = info[@"CFBundleShortVersionString"] ?: @"";
	self.fbBuild = info[@"CFBundleVersion"] ?: @"";
	self.fbAppVersion = info[@"FBAppVersion"] ?: @"";
}

- (NSString *)formattedDateFromTimestamp:(NSTimeInterval)timestamp {
	if (timestamp <= 0) {
		return @"Never";
	}
	NSDate *date = [NSDate dateWithTimeIntervalSince1970:timestamp];
	if (!date) {
		return @"";
	}
	NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
	formatter.dateStyle = NSDateFormatterMediumStyle;
	formatter.timeStyle = NSDateFormatterMediumStyle;
	return [formatter stringFromDate:date] ?: @"";
}

- (NSDictionary *)facebookInfoFromDisk {
	NSArray<NSString *> *roots = @[
		@"/var/containers/Bundle/Application",
		@"/Applications",
		@"/var/jb/Applications"
	];
	NSFileManager *fm = [NSFileManager defaultManager];
	for (NSString *root in roots) {
		NSArray *items = [fm contentsOfDirectoryAtPath:root error:nil];
		for (NSString *entry in items) {
			NSString *appPath = [root stringByAppendingPathComponent:entry];
			NSString *fbApp = [appPath stringByAppendingPathComponent:@"Facebook.app"];
			NSString *plist = [fbApp stringByAppendingPathComponent:@"Info.plist"];
			NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:plist];
			if (![info isKindOfClass:[NSDictionary class]]) {
				continue;
			}
			NSString *bundleId = info[@"CFBundleIdentifier"];
			if ([bundleId isKindOfClass:[NSString class]] && [bundleId isEqualToString:@"com.facebook.Facebook"]) {
				return info;
			}
		}
	}
	return nil;
}

- (NSInteger)indexForCurrentSelection {
	for (NSInteger i = 0; i < (NSInteger)self.deviceProfiles.count; i++) {
		NSDictionary *profile = self.deviceProfiles[i];
		NSString *name = profile[@"name"];
		NSString *machine = profile[@"machine"];
		if (self.selectedMachine.length && machine.length && [self.selectedMachine isEqualToString:machine]) {
			return i;
		}
		if (!self.selectedMachine.length && self.selectedDeviceName.length && [self.selectedDeviceName isEqualToString:name]) {
			return i;
		}
	}
	return NSNotFound;
}

- (void)applyDeviceName:(NSString *)name machine:(NSString *)machine {
	if (name.length) {
		self.selectedDeviceName = name;
	}
	if (machine.length) {
		self.selectedMachine = machine;
	}
	[self savePrefs];
	[self.tableView reloadSections:[NSIndexSet indexSetWithIndex:SonInfoSectionDevices] withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (void)promptCustomProfileWithName:(NSString *)name machine:(NSString *)machine {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Custom Device"
																   message:@"Nhập tên máy và hw.machine"
															preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
		field.placeholder = @"Device name (vd: iPhone 14 Pro Max)";
		field.text = name ?: @"";
	}];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
		field.placeholder = @"hw.machine (vd: iPhone15,3)";
		field.text = machine ?: @"";
	}];
	[alert addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
		NSString *deviceName = alert.textFields.firstObject.text ?: @"";
		NSString *machineValue = alert.textFields.lastObject.text ?: @"";
		if (!deviceName.length) {
			deviceName = self.selectedDeviceName ?: kDefaultDeviceName;
		}
		[self applyDeviceName:deviceName machine:machineValue];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Actions

- (void)tweakSwitchChanged:(UISwitch *)sender {
	self.tweakEnabled = sender.isOn;
	if (!self.tweakEnabled) {
		self.spoofEnabled = NO;
	}
	[self savePrefs];
	[self.tableView reloadSections:[NSIndexSet indexSetWithIndex:SonInfoSectionTweak] withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (void)spoofSwitchChanged:(UISwitch *)sender {
	self.spoofEnabled = sender.isOn;
	[self savePrefs];
}

- (void)fbVersionSwitchChanged:(UISwitch *)sender {
	self.autoFBVersionEnabled = sender.isOn;
	[self savePrefs];
}

- (void)verboseSwitchChanged:(UISwitch *)sender {
	self.verboseLogsEnabled = sender.isOn;
	[self savePrefs];
}

#pragma mark - Table View

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
	return SonInfoSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
	switch (section) {
		case SonInfoSectionTweak:
			return 4;
		case SonInfoSectionDevices:
			return self.deviceProfiles.count + 1;
		case SonInfoSectionFacebook:
			return 5;
		default:
			return 0;
	}
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
	switch (section) {
		case SonInfoSectionTweak:
			return @"Tweak";
		case SonInfoSectionDevices:
			return @"Device Profiles";
		case SonInfoSectionFacebook:
			return @"Facebook";
		default:
			return nil;
	}
}

- (UITableViewCell *)switchCellWithTitle:(NSString *)title value:(BOOL)value action:(SEL)action enabled:(BOOL)enabled {
	UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
	cell.textLabel.text = title;
	UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
	toggle.on = value;
	toggle.enabled = enabled;
	[toggle addTarget:self action:action forControlEvents:UIControlEventValueChanged];
	cell.accessoryView = toggle;
	cell.selectionStyle = UITableViewCellSelectionStyleNone;
	return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	if (indexPath.section == SonInfoSectionTweak) {
		if (indexPath.row == 0) {
			return [self switchCellWithTitle:@"Enable Tweak"
										value:self.tweakEnabled
									   action:@selector(tweakSwitchChanged:)
									  enabled:YES];
		}
		if (indexPath.row == 1) {
			return [self switchCellWithTitle:@"Enable Device Spoof"
									   value:self.spoofEnabled
									  action:@selector(spoofSwitchChanged:)
									 enabled:self.tweakEnabled];
		}
		if (indexPath.row == 2) {
			return [self switchCellWithTitle:@"Auto Latest FB Version"
									   value:self.autoFBVersionEnabled
									  action:@selector(fbVersionSwitchChanged:)
									 enabled:self.tweakEnabled];
		}
		return [self switchCellWithTitle:@"Verbose Logs"
								   value:self.verboseLogsEnabled
								  action:@selector(verboseSwitchChanged:)
								 enabled:self.tweakEnabled];
	}

	if (indexPath.section == SonInfoSectionDevices) {
		UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
		NSInteger currentIndex = [self indexForCurrentSelection];
		if (indexPath.row < (NSInteger)self.deviceProfiles.count) {
			NSDictionary *profile = self.deviceProfiles[indexPath.row];
			NSString *name = profile[@"name"] ?: @"";
			NSString *machine = profile[@"machine"] ?: @"";
			cell.textLabel.text = name;
			cell.detailTextLabel.text = machine.length ? [NSString stringWithFormat:@"hw.machine: %@", machine] : @"Nhập hw.machine để spoof";
			cell.accessoryType = (currentIndex != NSNotFound && currentIndex == indexPath.row) ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
		} else {
			cell.textLabel.text = @"Custom…";
			cell.detailTextLabel.text = @"Tự nhập tên máy + hw.machine";
			cell.accessoryType = (currentIndex == NSNotFound) ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
		}
		return cell;
	}

	if (indexPath.section == SonInfoSectionFacebook) {
		UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
		cell.selectionStyle = UITableViewCellSelectionStyleNone;
		if (indexPath.row == 0) {
			cell.textLabel.text = @"Version";
			cell.detailTextLabel.text = self.fbVersion.length ? self.fbVersion : @"";
		} else if (indexPath.row == 1) {
			cell.textLabel.text = @"Build";
			cell.detailTextLabel.text = self.fbBuild.length ? self.fbBuild : @"";
		} else if (indexPath.row == 2) {
			cell.textLabel.text = @"FBAppVersion";
			cell.detailTextLabel.text = self.fbAppVersion.length ? self.fbAppVersion : @"";
		} else if (indexPath.row == 3) {
			cell.textLabel.text = @"Spoofed Version";
			cell.detailTextLabel.text = self.spoofedFBVersion.length ? self.spoofedFBVersion : @"";
		} else {
			cell.textLabel.text = @"Last Check";
			cell.detailTextLabel.text = self.fbLastCheckText.length ? self.fbLastCheckText : @"";
		}
		return cell;
	}

	return [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	if (indexPath.section != SonInfoSectionDevices) {
		return;
	}
	if (indexPath.row < (NSInteger)self.deviceProfiles.count) {
		NSDictionary *profile = self.deviceProfiles[indexPath.row];
		NSString *name = profile[@"name"] ?: @"";
		NSString *machine = profile[@"machine"] ?: @"";
		if (!machine.length) {
			[self promptCustomProfileWithName:name machine:self.selectedMachine];
			return;
		}
		[self applyDeviceName:name machine:machine];
		return;
	}
	[self promptCustomProfileWithName:self.selectedDeviceName machine:self.selectedMachine];
}

@end
