#import "XXRootViewController.h"
#import "XXSonInfoViewController.h"
#import <QuartzCore/QuartzCore.h>
#import <spawn.h>
#import <sys/wait.h>

static NSString *const kToolPath = @"/usr/local/bin/sonfbctl";

@interface XXRootViewController ()
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *backups;
@property (nonatomic, copy) NSString *selectedBackup;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UIButton *backupButton;
@property (nonatomic, strong) UIButton *restoreButton;
@property (nonatomic, strong) UIButton *wipeButton;
@property (nonatomic, strong) UIButton *infoButton;
@property (nonatomic, strong) UIButton *sonInfoButton;
@property (nonatomic, strong) UIView *headerView;
@end

@implementation XXRootViewController

- (void)viewDidLoad {
	[super viewDidLoad];

	self.title = @"SonFB";
	self.backups = [NSMutableArray array];
	self.tableView.tableFooterView = [UIView new];

	[self setupHeader];
	[self setupSpinner];
	[self loadBackups];
}

- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	[self layoutHeader];
}

- (void)setupSpinner {
	self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
	self.spinner.hidesWhenStopped = YES;
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:self.spinner];
}

- (void)setupHeader {
	CGFloat padding = 12.0;
	CGFloat buttonHeight = 44.0;
	CGFloat width = self.tableView.bounds.size.width;
	CGFloat totalHeight = (buttonHeight + padding) * 2 + padding;
	self.headerView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, totalHeight)];
	self.headerView.autoresizingMask = UIViewAutoresizingFlexibleWidth;

	self.backupButton = [self actionButtonWithTitle:@"Backup" selector:@selector(backupTapped:)];
	self.restoreButton = [self actionButtonWithTitle:@"Restore" selector:@selector(restoreTapped:)];
	self.wipeButton = [self actionButtonWithTitle:@"Xóa dữ liệu" selector:@selector(wipeTapped:)];
	self.infoButton = [self actionButtonWithTitle:@"Check" selector:@selector(infoTapped:)];
	self.sonInfoButton = [self actionButtonWithTitle:@"SonInfo" selector:@selector(sonInfoTapped:)];

	CGFloat buttonWidth = (width - padding * 4) / 3.0;
	// Hàng 1: Backup, Restore, Wipe
	self.backupButton.frame = CGRectMake(padding, padding, buttonWidth, buttonHeight);
	self.restoreButton.frame = CGRectMake(CGRectGetMaxX(self.backupButton.frame) + padding, padding, buttonWidth, buttonHeight);
	self.wipeButton.frame = CGRectMake(CGRectGetMaxX(self.restoreButton.frame) + padding, padding, buttonWidth, buttonHeight);
	
	// Hàng 2: Check + SonInfo
	CGFloat row2Width = (width - padding * 3) / 2.0;
	self.infoButton.frame = CGRectMake(padding, CGRectGetMaxY(self.backupButton.frame) + padding, row2Width, buttonHeight);
	self.sonInfoButton.frame = CGRectMake(CGRectGetMaxX(self.infoButton.frame) + padding, CGRectGetMinY(self.infoButton.frame), row2Width, buttonHeight);

	self.backupButton.autoresizingMask = UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleWidth;
	self.restoreButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleWidth;
	self.wipeButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleWidth;
	self.infoButton.autoresizingMask = UIViewAutoresizingFlexibleWidth;
	self.sonInfoButton.autoresizingMask = UIViewAutoresizingFlexibleWidth;

	[self.headerView addSubview:self.backupButton];
	[self.headerView addSubview:self.restoreButton];
	[self.headerView addSubview:self.wipeButton];
	[self.headerView addSubview:self.infoButton];
	[self.headerView addSubview:self.sonInfoButton];
	self.tableView.tableHeaderView = self.headerView;
}

- (void)layoutHeader {
	if (!self.headerView) {
		return;
	}
	CGFloat padding = 12.0;
	CGFloat buttonHeight = 44.0;
	CGFloat width = self.tableView.bounds.size.width;
	CGFloat totalHeight = (buttonHeight + padding) * 2 + padding;
	self.headerView.frame = CGRectMake(0, 0, width, totalHeight);
	CGFloat buttonWidth = (width - padding * 4) / 3.0;
	self.backupButton.frame = CGRectMake(padding, padding, buttonWidth, buttonHeight);
	self.restoreButton.frame = CGRectMake(CGRectGetMaxX(self.backupButton.frame) + padding, padding, buttonWidth, buttonHeight);
	self.wipeButton.frame = CGRectMake(CGRectGetMaxX(self.restoreButton.frame) + padding, padding, buttonWidth, buttonHeight);
	
	CGFloat row2Width = (width - padding * 3) / 2.0;
	self.infoButton.frame = CGRectMake(padding, CGRectGetMaxY(self.backupButton.frame) + padding, row2Width, buttonHeight);
	self.sonInfoButton.frame = CGRectMake(CGRectGetMaxX(self.infoButton.frame) + padding, CGRectGetMinY(self.infoButton.frame), row2Width, buttonHeight);
}

- (UIButton *)actionButtonWithTitle:(NSString *)title selector:(SEL)selector {
	UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
	[button setTitle:title forState:UIControlStateNormal];
	button.layer.cornerRadius = 8.0;
	button.layer.borderWidth = 1.0;
	button.layer.borderColor = [UIColor colorWithWhite:0.85 alpha:1.0].CGColor;
	[button addTarget:self action:selector forControlEvents:UIControlEventTouchUpInside];
	return button;
}

- (void)setLoading:(BOOL)loading {
	self.backupButton.enabled = !loading;
	self.restoreButton.enabled = !loading;
	self.wipeButton.enabled = !loading;
	self.infoButton.enabled = !loading;
	if (loading) {
		[self.spinner startAnimating];
	} else {
		[self.spinner stopAnimating];
	}
}

- (void)backupTapped:(id)sender {
	[self runActionWithConfirmation:@"Tạo backup mới?" action:^{
		[self runToolCommand:@"backup" argument:nil completion:^(NSDictionary *result) {
			if ([result[@"ok"] boolValue]) {
				[self showMessage:@"Đã tạo backup."];
				[self loadBackups];
			} else {
				[self showMessage:result[@"error"] ?: @"Backup thất bại."];
			}
		}];
	}];
}

- (void)restoreTapped:(id)sender {
	if (!self.selectedBackup.length) {
		[self showMessage:@"Chọn một backup để restore."];
		return;
	}
	[self runActionWithConfirmation:@"Restore sẽ ghi đè dữ liệu hiện tại. Tiếp tục?" action:^{
		[self runToolCommand:@"restore" argument:self.selectedBackup completion:^(NSDictionary *result) {
			if ([result[@"ok"] boolValue]) {
				[self showMessage:@"Đã restore xong."];
			} else {
				[self showMessage:result[@"error"] ?: @"Restore thất bại."];
			}
		}];
	}];
}

- (void)wipeTapped:(id)sender {
	[self runActionWithConfirmation:@"Xóa sạch dữ liệu + Keychain Facebook (sẽ đăng xuất). Tiếp tục?" action:^{
		[self runToolCommand:@"wipeall" argument:nil completion:^(NSDictionary *result) {
			if ([result[@"ok"] boolValue]) {
				NSString *randomDevice = result[@"random_device"] ?: @"";
				NSString *randomMachine = result[@"random_machine"] ?: @"";
				if (randomDevice.length && randomMachine.length) {
					[self showMessage:[NSString stringWithFormat:@"Đã xóa sạch dữ liệu + Keychain. Đã random máy: %@ (%@).", randomDevice, randomMachine]];
				} else if (randomDevice.length) {
					[self showMessage:[NSString stringWithFormat:@"Đã xóa sạch dữ liệu + Keychain. Đã random máy: %@.", randomDevice]];
				} else {
					[self showMessage:@"Đã xóa sạch dữ liệu + Keychain."];
				}
			} else {
				[self showMessage:result[@"error"] ?: @"Xóa dữ liệu thất bại."];
			}
		}];
	}];
}

- (void)infoTapped:(id)sender {
	if (self.selectedBackup.length) {
		[self runToolCommand:@"check" argument:self.selectedBackup completion:^(NSDictionary *result) {
			if ([result[@"ok"] boolValue]) {
				[self showCheckResult:result];
			} else {
				[self showMessage:result[@"error"] ?: @"Check thất bại."];
			}
		}];
		return;
	}

	[self runToolCommand:@"check-current" argument:nil completion:^(NSDictionary *result) {
		if ([result[@"ok"] boolValue]) {
			[self showCheckResult:result];
		} else {
			[self showMessage:result[@"error"] ?: @"Check thất bại."];
		}
	}];
}

- (void)sonInfoTapped:(id)sender {
	XXSonInfoViewController *vc = [[XXSonInfoViewController alloc] init];
	[self.navigationController pushViewController:vc animated:YES];
}

- (NSString *)formatBytes:(unsigned long long)bytes {
	double size = (double)bytes;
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

- (void)showCheckResult:(NSDictionary *)info {
	NSMutableString *msg = [NSMutableString string];
	NSString *backup = info[@"backup"] ?: @"";
	if (backup.length) {
		[msg appendFormat:@"Backup: %@\n", backup];
	} else {
		[msg appendString:@"Current app state\n"];
	}
	NSString *size = info[@"size"];
	if (size.length) {
		[msg appendFormat:@"Size: %@\n", size];
	} else {
		unsigned long long total = 0;
		for (NSDictionary *c in info[@"containers"] ?: @[]) {
			total += [c[@"size_bytes"] unsignedLongLongValue];
		}
		if (total > 0) {
			[msg appendFormat:@"Size: %@\n", [self formatBytes:total]];
		}
	}

	NSNumber *keychainItems = info[@"keychain_items"];
	NSDictionary *kc = info[@"keychain"];
	if (kc && [kc isKindOfClass:[NSDictionary class]] && kc[@"items"]) {
		keychainItems = kc[@"items"];
	}
	if (keychainItems) {
		[msg appendFormat:@"Keychain items: %@\n", keychainItems];
	}

	NSNumber *extrasCount = info[@"extras_count"];
	NSArray *extras = info[@"extras"];
	NSUInteger extrasTotal = extrasCount ? extrasCount.unsignedIntegerValue : extras.count;
	if (extrasTotal > 0) {
		[msg appendFormat:@"Extras: %lu\n", (unsigned long)extrasTotal];
	}

	NSNumber *leftoverCount = info[@"leftovers_count"];
	NSArray *leftovers = info[@"leftovers"];
	NSUInteger leftoverTotal = leftoverCount ? leftoverCount.unsignedIntegerValue : leftovers.count;
	if (leftoverTotal > 0) {
		[msg appendFormat:@"Leftovers: %lu\n", (unsigned long)leftoverTotal];
		NSUInteger previewCount = MIN((NSUInteger)3, leftovers.count);
		for (NSUInteger i = 0; i < previewCount; i++) {
			NSDictionary *entry = leftovers[i];
			NSString *path = entry[@"path"] ?: @"";
			NSString *sizeInfo = entry[@"size"] ?: @"";
			if (sizeInfo.length) {
				[msg appendFormat:@"- %@ (%@)\n", path, sizeInfo];
			} else if (path.length) {
				[msg appendFormat:@"- %@\n", path];
			}
		}
	}

	NSString *saved = info[@"saved"];
	if (saved.length) {
		[msg appendFormat:@"Saved: %@\n", saved];
	}

	if (!msg.length) {
		msg = [@"No info." mutableCopy];
	}
	[self showMessage:msg];
}

- (void)loadBackups {
	[self runToolCommand:@"list" argument:nil completion:^(NSDictionary *result) {
		if (![result[@"ok"] boolValue]) {
			[self showMessage:result[@"error"] ?: @"Không lấy được danh sách backup."];
			return;
		}
		NSArray *items = result[@"backups"] ?: @[];
		[self.backups removeAllObjects];
		[self.backups addObjectsFromArray:items];
		self.selectedBackup = nil;
		[self.tableView reloadData];
	}];
}

- (void)runToolCommand:(NSString *)command argument:(NSString *)argument completion:(void (^)(NSDictionary *result))completion {
	[self setLoading:YES];
	dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
		NSError *error = nil;
		NSDictionary *result = [self runToolWithArguments:(argument ? @[command, argument] : @[command]) error:&error];
		if (!result) {
			result = @{ @"ok": @NO, @"error": error.localizedDescription ?: @"Không chạy được helper." };
		}
		dispatch_async(dispatch_get_main_queue(), ^{
			[self setLoading:NO];
			if (completion) {
				completion(result);
			}
		});
	});
}

- (NSDictionary *)runToolWithArguments:(NSArray<NSString *> *)arguments error:(NSError **)error {
	if (![[NSFileManager defaultManager] isExecutableFileAtPath:kToolPath]) {
		if (error) {
			*error = [NSError errorWithDomain:@"SonFB" code:1 userInfo:@{ NSLocalizedDescriptionKey: @"Không tìm thấy helper sonfbctl." }];
		}
		return nil;
	}

	NSMutableArray<NSString *> *argv = [NSMutableArray arrayWithObject:kToolPath];
	[argv addObjectsFromArray:arguments];

	int outPipe[2];
	int errPipe[2];
	if (pipe(outPipe) != 0 || pipe(errPipe) != 0) {
		if (error) {
			*error = [NSError errorWithDomain:@"SonFB" code:2 userInfo:@{ NSLocalizedDescriptionKey: @"Không tạo được pipe." }];
		}
		return nil;
	}

	posix_spawn_file_actions_t actions;
	posix_spawn_file_actions_init(&actions);
	posix_spawn_file_actions_adddup2(&actions, outPipe[1], STDOUT_FILENO);
	posix_spawn_file_actions_adddup2(&actions, errPipe[1], STDERR_FILENO);
	posix_spawn_file_actions_addclose(&actions, outPipe[0]);
	posix_spawn_file_actions_addclose(&actions, errPipe[0]);

	char **cargv = (char **)calloc(argv.count + 1, sizeof(char *));
	for (NSUInteger i = 0; i < argv.count; i++) {
		cargv[i] = (char *)[argv[i] UTF8String];
	}

	pid_t pid = 0;
	extern char **environ;
	int status = posix_spawn(&pid, kToolPath.UTF8String, &actions, NULL, cargv, environ);
	posix_spawn_file_actions_destroy(&actions);
	close(outPipe[1]);
	close(errPipe[1]);
	free(cargv);

	if (status != 0) {
		if (error) {
			*error = [NSError errorWithDomain:@"SonFB" code:status userInfo:@{ NSLocalizedDescriptionKey: @"Không chạy được helper." }];
		}
		return nil;
	}

	NSMutableData *outData = [NSMutableData data];
	NSMutableData *errData = [NSMutableData data];
	char buffer[4096];
	ssize_t bytes = 0;
	while ((bytes = read(outPipe[0], buffer, sizeof(buffer))) > 0) {
		[outData appendBytes:buffer length:(NSUInteger)bytes];
	}
	while ((bytes = read(errPipe[0], buffer, sizeof(buffer))) > 0) {
		[errData appendBytes:buffer length:(NSUInteger)bytes];
	}
	close(outPipe[0]);
	close(errPipe[0]);
	waitpid(pid, NULL, 0);

	if (outData.length == 0 && errData.length > 0) {
		NSString *errString = [[NSString alloc] initWithData:errData encoding:NSUTF8StringEncoding] ?: @"Helper lỗi.";
		return @{ @"ok": @NO, @"error": errString };
	}

	if (outData.length == 0) {
		return @{ @"ok": @NO, @"error": @"Helper không trả dữ liệu." };
	}

	NSError *jsonError = nil;
	NSDictionary *json = [NSJSONSerialization JSONObjectWithData:outData options:0 error:&jsonError];
	if (!json || jsonError) {
		NSString *raw = [[NSString alloc] initWithData:outData encoding:NSUTF8StringEncoding] ?: @"Không parse được JSON.";
		return @{ @"ok": @NO, @"error": raw };
	}
	return json;
}

- (void)runActionWithConfirmation:(NSString *)message action:(void (^)(void))action {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"SonFB" message:message preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull act) {
		if (action) {
			action();
		}
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)showMessage:(NSString *)message {
	if (!message.length) {
		return;
	}
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"SonFB" message:message preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
	[self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Table View Data Source

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
	return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
	return self.backups.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	static NSString *CellIdentifier = @"BackupCell";
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:CellIdentifier];

	if (!cell) {
		cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:CellIdentifier];
	}

	NSDictionary *item = self.backups[indexPath.row];
	NSString *name = item[@"name"] ?: @"";
	NSString *createdAt = item[@"created_at"] ?: @"";
	cell.textLabel.text = name;
	cell.detailTextLabel.text = createdAt.length ? [NSString stringWithFormat:@"Tạo lúc: %@", createdAt] : @"";
	cell.accessoryType = [name isEqualToString:self.selectedBackup] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
	return cell;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
	if (editingStyle != UITableViewCellEditingStyleDelete) {
		return;
	}
	NSDictionary *item = self.backups[indexPath.row];
	NSString *name = item[@"name"];
	if (!name.length) {
		return;
	}
	[self runActionWithConfirmation:@"Xóa backup này?" action:^{
		[self runToolCommand:@"delete" argument:name completion:^(NSDictionary *result) {
			if ([result[@"ok"] boolValue]) {
				[self.backups removeObjectAtIndex:indexPath.row];
				if ([self.selectedBackup isEqualToString:name]) {
					self.selectedBackup = nil;
				}
				[self.tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
			} else {
				[self showMessage:result[@"error"] ?: @"Xóa backup thất bại."];
			}
		}];
	}];
}

#pragma mark - Table View Delegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
	NSDictionary *item = self.backups[indexPath.row];
	NSString *name = item[@"name"];
	self.selectedBackup = name;
	[tableView reloadData];
}

@end
