#import <CepheiPrefs/CepheiPrefs.h>
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <Preferences/PSTableCell.h>
#import <Preferences/PSSwitchTableCell.h>

#define SPBTintColor [UIColor colorWithRed:0.12f green:0.53f blue:0.64f alpha:1]
#define SPBBarColor [UIColor colorWithRed:0.02f green:0.29f blue:0.37f alpha:1]

// The looks shared by all pages. A specifier with a `tile` gets an icon like the ones in Settings, one with a `url` opens it.
@interface SPBListController : HBListController
- (UIImage *)tileWithSymbol:(NSString *)symbol image:(NSString *)image color:(NSString *)color;
- (void)setDetailText:(NSString *)text forID:(NSString *)identifier;
@end

// A row with a `detailText` on the right, followed by an `accessorySymbol`. Looks and works the same on every iOS version,
// newer ones replace Apple's own rows by a kind that can't be changed afterwards.
@interface SPBRowCell : PSTableCell
@end

// iOS 26 replaces Apple's own switch row by one that ignores the color, but leaves this one alone
@interface SPBSwitchCell : PSSwitchTableCell
@end
