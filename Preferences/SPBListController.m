#import "SPBListController.h"

@implementation SPBListController

- (instancetype)init {
	self = [super init];

	if (self) {
		HBAppearanceSettings *appearanceSettings = [[HBAppearanceSettings alloc] init];
		appearanceSettings.tintColor = SPBTintColor;
		appearanceSettings.largeTitleStyle = HBAppearanceSettingsLargeTitleStyleNever;
		appearanceSettings.userInterfaceStyle = UIUserInterfaceStyleDark;
		appearanceSettings.statusBarStyle = UIStatusBarStyleLightContent;
		appearanceSettings.navigationBarTintColor = [UIColor whiteColor];
		appearanceSettings.navigationBarTitleColor = [UIColor whiteColor];
		appearanceSettings.navigationBarBackgroundColor = SPBBarColor;
		self.hb_appearanceSettings = appearanceSettings;
	}
	return self;
}

- (NSMutableArray *)loadSpecifiersFromPlistName:(NSString *)name target:(PSListController *)target {
	NSMutableArray *specifiers = [super loadSpecifiersFromPlistName:name target:target];
	for (PSSpecifier *specifier in specifiers) {
		NSDictionary *tile = specifier.properties[@"tile"];
		if (tile) {
			[specifier setProperty:[self tileWithSymbol:tile[@"symbol"] image:tile[@"image"] color:tile[@"color"]] forKey:@"iconImage"];
		}
		if (specifier.properties[@"url"]) {
			specifier.buttonAction = @selector(hb_openURL:);
		}
	}
	return specifiers;
}

- (UIImage *)tileWithSymbol:(NSString *)symbol image:(NSString *)image color:(NSString *)color {
	UIImage *glyph;
	if (symbol) {
		UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold];
		glyph = [[UIImage systemImageNamed:symbol withConfiguration:configuration] imageWithTintColor:[UIColor whiteColor] renderingMode:UIImageRenderingModeAlwaysOriginal];
	} else {
		glyph = [UIImage imageNamed:image inBundle:[NSBundle bundleForClass:[SPBListController class]] compatibleWithTraitCollection:nil];
	}

	unsigned int rgb = 0;
	[[NSScanner scannerWithString:color] scanHexInt:&rgb];
	CGFloat red = (rgb >> 16) / 255.f, green = (rgb >> 8 & 0xff) / 255.f, blue = (rgb & 0xff) / 255.f;

	CGRect bounds = CGRectMake(0, 0, 29, 29);
	UIImage *tile = [[[UIGraphicsImageRenderer alloc] initWithSize:bounds.size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
		[[UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:7] addClip];
		// slightly lighter at the top
		NSArray *colors = @[ (id)[UIColor colorWithRed:red + 0.08f green:green + 0.08f blue:blue + 0.08f alpha:1].CGColor, (id)[UIColor colorWithRed:red - 0.04f green:green - 0.04f blue:blue - 0.04f alpha:1].CGColor ];
		CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
		CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
		CGContextDrawLinearGradient(context.CGContext, gradient, CGPointZero, CGPointMake(0, 29), 0);
		CGGradientRelease(gradient);
		CGColorSpaceRelease(space);

		CGSize size = glyph.size;
		CGFloat scale = symbol ? 1 : 18 / MAX(size.width, size.height);
		size = CGSizeMake(size.width * scale, size.height * scale);
		[glyph drawInRect:CGRectMake((29 - size.width) / 2, (29 - size.height) / 2, size.width, size.height)];
	}];
	return [tile imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

// Reloading the row instead makes the page lose its header on iOS 26
- (void)setDetailText:(NSString *)text forID:(NSString *)identifier {
	PSSpecifier *specifier = [self specifierForID:identifier];
	[specifier setProperty:text forKey:@"detailText"];
	[[self cachedCellForSpecifier:specifier] refreshCellContentsWithSpecifier:specifier];
}

@end

@implementation SPBRowCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier specifier:(PSSpecifier *)specifier {
	return [super initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:reuseIdentifier specifier:specifier];
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
	[super refreshCellContentsWithSpecifier:specifier];
	self.detailTextLabel.text = specifier.properties[@"detailText"];

	NSString *symbol = specifier.properties[@"accessorySymbol"];
	BOOL chosen = [symbol isEqualToString:@"checkmark"];
	UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:chosen ? 17 : 13 weight:UIImageSymbolWeightSemibold];
	UIImageView *accessory = [[UIImageView alloc] initWithImage:symbol ? [UIImage systemImageNamed:symbol withConfiguration:configuration] : nil];
	accessory.tintColor = chosen ? SPBTintColor : [UIColor tertiaryLabelColor];
	// an empty one keeps Apple's arrow away
	self.accessoryView = specifier.cellType == PSLinkCell ? accessory : nil;
	UIAccessibilityTraits traits = self.accessibilityTraits;
	self.accessibilityTraits = chosen ? traits | UIAccessibilityTraitSelected : traits & ~UIAccessibilityTraitSelected;
}

@end

@implementation SPBSwitchCell

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
	[super refreshCellContentsWithSpecifier:specifier];
	((UISwitch *)self.control).onTintColor = SPBTintColor;
}

@end
