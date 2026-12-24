#import "SPBListController.h"

// posted with an NSNumber when Sonitus is switched on or off
#define SPBEnabledChanged @"SPBEnabledChanged"

@interface SPBRootListController : SPBListController
@end

@interface PSSpecifierCustom : PSSpecifier
- (void)setValues:(id)arg1 titles:(id)arg2;
@end
