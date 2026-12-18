#define main emoon_open_dialog_helper_main
#include "../src/open_dialog.m"
#undef main
#include <assert.h>
#include <stdio.h>

// Checks the actual helper option decoding without opening a modal panel.
int main(void) {
  @autoreleasepool {
    BOOL files, directories;
    for (NSDictionary *options in @[@{}, @{@"properties": @[]},
                                     @{@"properties": @[@"multiSelections"]}]) {
      EmoonSelectionModes(EmoonProperties(options), &files, &directories);
      assert(files && !directories);
    }
    EmoonSelectionModes(@[@"openDirectory"], &files, &directories);
    assert(!files && directories);
    EmoonSelectionModes(@[@"openFile", @"openDirectory"], &files, &directories);
    assert(files && directories);
    assert(EmoonAllowedFileTypes(@{@"filters": @[@{@"extensions": @[@"txt", @"*"]}]}) == nil);
    NSArray *extensions = EmoonAllowedFileTypes(@{
      @"filters": @[@{@"extensions": @[@".txt", @"txt", @"md", @"a/b"]}]
    });
    assert(([extensions isEqual:@[@"txt", @"md"]]));
    if (@available(macOS 11.0, *)) {
      NSArray<UTType *> *contentTypes = EmoonContentTypes(extensions);
      assert(contentTypes.count == 2);
      assert([contentTypes.firstObject.preferredFilenameExtension isEqualToString:@"txt"]);
    }
    puts("NSOpenPanel option and UTType tests PASS");
  }
}
