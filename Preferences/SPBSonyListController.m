#import "SPBListController.h"

@interface SPBSonyListController : SPBListController
@end

@implementation SPBSonyListController {
	UISelectionFeedbackGenerator *_feedback;
}

- (NSArray *)specifiers {
	if (!_specifiers) {
		_specifiers = [self loadSpecifiersFromPlistName:@"Sony" target:self];
		[self showLevelOf:[self specifierForID:@"SonyNCValue"]];
		[self showLevelOf:[self specifierForID:@"SonyASMValue"]];
	}

	return _specifiers;
}

// in the row above the slider
- (void)showLevelOf:(PSSpecifier *)slider {
	NSInteger level = [[self readPreferenceValue:slider] integerValue];
	NSString *text = level <= 0 ? @"None" : level >= 20 ? @"Maximum" : [NSString stringWithFormat:@"%ld", (long)level];
	[self setDetailText:text forID:[slider.identifier stringByAppendingString:@"Text"]];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
	if (specifier.cellType != PSSliderCell) {
		[super setPreferenceValue:value specifier:specifier];
		return;
	}

	// called continuously while dragging, only whole levels count
	NSNumber *level = @(lroundf([value floatValue]));
	if ([level isEqual:[self readPreferenceValue:specifier]]) {
		return;
	}
	[super setPreferenceValue:level specifier:specifier];
	[self showLevelOf:specifier];

	_feedback = _feedback ?: [[UISelectionFeedbackGenerator alloc] init];
	[_feedback selectionChanged];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	UITableViewCell *cell = [super tableView:tableView cellForRowAtIndexPath:indexPath];
	// a slider belongs to the text above it, no line between them
	if ([self specifierAtIndexPath:indexPath].cellType == PSTitleValueCell) {
		cell.separatorInset = UIEdgeInsetsMake(0, 0, 0, 10000);
	}
	return cell;
}

- (void)reset:(PSSpecifier *)button {
	for (PSSpecifier *specifier in self.specifiers) {
		if (specifier.properties[@"key"]) {
			[super setPreferenceValue:specifier.properties[@"default"] specifier:specifier];
		}
	}
	[self reloadSpecifiers];
}

@end
