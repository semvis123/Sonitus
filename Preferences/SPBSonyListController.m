#import "SPBListController.h"

@interface SPBSonyListController : SPBListController
@end

@implementation SPBSonyListController {
	UISelectionFeedbackGenerator *_feedback;
}

- (NSArray *)specifiers {
	if (!_specifiers) {
		_specifiers = [self loadSpecifiersFromPlistName:@"Sony" target:self];
	}

	return _specifiers;
}

// the text above a slider, whose identifier is the slider's key followed by "Text"
- (NSString *)levelText:(PSSpecifier *)specifier {
	PSSpecifier *slider = [self specifierForID:[specifier.identifier stringByReplacingOccurrencesOfString:@"Text" withString:@""]];
	NSInteger level = [[self readPreferenceValue:slider] integerValue];
	return level <= 0 ? @"None" : level >= 20 ? @"Maximum" : [NSString stringWithFormat:@"%ld", (long)level];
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
	PSSpecifier *text = [self specifierForID:[specifier.identifier stringByAppendingString:@"Text"]];
	[self cachedCellForSpecifier:text].detailTextLabel.text = [self levelText:text];

	_feedback = _feedback ?: [[UISelectionFeedbackGenerator alloc] init];
	[_feedback selectionChanged];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	UITableViewCell *cell = [super tableView:tableView cellForRowAtIndexPath:indexPath];
	// a slider belongs to the text above it, no line between them
	if ([self specifierAtIndexPath:indexPath].cellType == PSTitleValueCell) {
		cell.separatorInset = UIEdgeInsetsMake(0, 10000, 0, -10000);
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
