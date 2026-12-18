#import <AppKit/AppKit.h>
#import <dispatch/dispatch.h>

static NSString *EmoonUTF8String(const char *bytes) {
  if (bytes == NULL) return nil;
  return [NSString stringWithUTF8String:bytes];
}

static NSArray<NSString *> *EmoonProperties(NSDictionary *options) {
  id value = options[@"properties"];
  if (![value isKindOfClass:[NSArray class]]) return @[ @"openFile" ];
  NSMutableArray<NSString *> *properties = [NSMutableArray array];
  for (id item in (NSArray *)value) {
    if ([item isKindOfClass:[NSString class]]) [properties addObject:(NSString *)item];
  }
  return properties;
}

static BOOL EmoonHasProperty(NSArray<NSString *> *properties, NSString *name) {
  return [properties containsObject:name];
}

static NSString *EmoonStringOption(NSDictionary *options, NSString *key) {
  id value = options[key];
  return [value isKindOfClass:[NSString class]] ? (NSString *)value : nil;
}

static NSArray<NSString *> *EmoonAllowedFileTypes(NSDictionary *options) {
  id filters = options[@"filters"];
  if (![filters isKindOfClass:[NSArray class]]) return nil;
  NSMutableArray<NSString *> *types = [NSMutableArray array];
  BOOL allowsAllTypes = NO;
  for (id filterValue in (NSArray *)filters) {
    if (![filterValue isKindOfClass:[NSDictionary class]]) continue;
    id extensions = ((NSDictionary *)filterValue)[@"extensions"];
    if (![extensions isKindOfClass:[NSArray class]]) continue;
    for (id extensionValue in (NSArray *)extensions) {
      if (![extensionValue isKindOfClass:[NSString class]]) continue;
      NSString *extension = (NSString *)extensionValue;
      while ([extension hasPrefix:@"."]) extension = [extension substringFromIndex:1];
      if ([extension isEqualToString:@"*"]) {
        allowsAllTypes = YES;
      } else if (extension.length > 0 &&
                 [extension rangeOfString:@"/"].location == NSNotFound &&
                 [extension rangeOfString:@"\\"].location == NSNotFound &&
                 ![types containsObject:extension]) {
        [types addObject:extension];
      }
    }
  }
  if (allowsAllTypes) return nil;
  return types;
}

static void EmoonApplyDefaultPath(NSOpenPanel *panel, NSString *path) {
  if (path.length == 0) return;
  NSFileManager *fileManager = [NSFileManager defaultManager];
  NSString *expanded = [path stringByExpandingTildeInPath];
  if (![expanded isAbsolutePath]) {
    expanded = [[fileManager currentDirectoryPath] stringByAppendingPathComponent:expanded];
  }
  BOOL isDirectory = NO;
  BOOL exists = [fileManager fileExistsAtPath:expanded isDirectory:&isDirectory];
  NSString *directory = exists && isDirectory ? expanded : [expanded stringByDeletingLastPathComponent];
  while (directory.length > 0) {
    BOOL candidateIsDirectory = NO;
    if ([fileManager fileExistsAtPath:directory isDirectory:&candidateIsDirectory] && candidateIsDirectory) break;
    NSString *parent = [directory stringByDeletingLastPathComponent];
    if ([parent isEqualToString:directory] || parent.length == 0) {
      directory = @"/";
      break;
    }
    directory = parent;
  }
  panel.directoryURL = [NSURL fileURLWithPath:directory isDirectory:YES];
}

static NSModalResponse EmoonRunPanelOnMainThread(NSOpenPanel *panel) {
  if ([NSThread isMainThread]) return [panel runModal];
  __block NSModalResponse response = NSModalResponseCancel;
  dispatch_sync(dispatch_get_main_queue(), ^{
    response = [panel runModal];
  });
  return response;
}

static int EmoonFail(NSString *message) {
  NSString *line = [NSString stringWithFormat:@"emoon-open-dialog: %@\n", message];
  NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
  [[NSFileHandle fileHandleWithStandardError] writeData:data];
  return 1;
}

static int EmoonWriteResult(BOOL canceled, NSArray<NSString *> *filePaths) {
  NSDictionary *result = @{
    @"canceled": @(canceled),
    @"filePaths": filePaths,
  };
  NSError *error = nil;
  NSData *json = [NSJSONSerialization dataWithJSONObject:result options:0 error:&error];
  if (json == nil) {
    return EmoonFail(error != nil ? error.localizedDescription : @"could not encode result");
  }
  NSMutableData *output = [json mutableCopy];
  [output appendBytes:"\n" length:1];
  [[NSFileHandle fileHandleWithStandardOutput] writeData:output];
  return 0;
}

int main(int argc, const char *argv[]) {
  @autoreleasepool {
    if (argc != 2) return EmoonFail(@"expected exactly one JSON options argument");
    NSString *jsonText = EmoonUTF8String(argv[1]);
    if (jsonText == nil) return EmoonFail(@"options argument is not valid UTF-8");

    NSError *error = nil;
    NSData *jsonData = [jsonText dataUsingEncoding:NSUTF8StringEncoding];
    id parsed = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:&error];
    if (![parsed isKindOfClass:[NSDictionary class]]) {
      return EmoonFail(@"options argument must be a JSON object");
    }

    NSDictionary *options = (NSDictionary *)parsed;
    NSArray<NSString *> *properties = EmoonProperties(options);

    NSApplication *application = [NSApplication sharedApplication];
    [application setActivationPolicy:NSApplicationActivationPolicyAccessory];
    [application finishLaunching];

    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = EmoonHasProperty(properties, @"openFile");
    panel.canChooseDirectories = EmoonHasProperty(properties, @"openDirectory");
    panel.allowsMultipleSelection = EmoonHasProperty(properties, @"multiSelections");
    panel.canCreateDirectories = EmoonHasProperty(properties, @"createDirectory");
    panel.showsHiddenFiles = EmoonHasProperty(properties, @"showHiddenFiles");

    NSString *defaultPath = EmoonStringOption(options, @"defaultPath");
    if (defaultPath != nil) EmoonApplyDefaultPath(panel, defaultPath);
    NSString *title = EmoonStringOption(options, @"title");
    if (title != nil) panel.title = title;
    NSString *buttonLabel = EmoonStringOption(options, @"buttonLabel");
    if (buttonLabel != nil) panel.prompt = buttonLabel;

    NSArray<NSString *> *allowedTypes = EmoonAllowedFileTypes(options);
    if (panel.canChooseFiles && allowedTypes.count > 0) panel.allowedFileTypes = allowedTypes;

    [application activateIgnoringOtherApps:YES];
    NSModalResponse response = EmoonRunPanelOnMainThread(panel);
    BOOL canceled = response != NSModalResponseOK;
    NSMutableArray<NSString *> *filePaths = [NSMutableArray array];
    if (!canceled) {
      for (NSURL *url in panel.URLs) {
        if ([url isFileURL] && url.path != nil) [filePaths addObject:url.path];
      }
    }
    return EmoonWriteResult(canceled, filePaths);
  }
}
