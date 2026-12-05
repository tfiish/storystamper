#!/bin/bash
# Enforces the one rule DesignSystem.swift states: a view contains no raw
# design values. Geometry, color alpha, motion, stroke patterns, fonts, and
# colors all come from a named token, so the interface has one place to change
# and no two controls drift apart by a point or a shade.
#
# Scope for the design-system rules is Sources/StoryStamper/Views.
# DesignSystem.swift is where the values live, and the renderer and exporter
# do arithmetic on pixels rather than drawing chrome, so neither is checked
# there. The two house rules at the end cover all of Sources.
#
# What is flagged in a view:
#   1. A numeric literal anywhere inside a call the interface draws with—
#      .frame, .padding, .opacity, .shadow, Color, StrokeStyle, and the rest
#      of DRAWING_CALLS—including in a call nested inside one. Parentheses are
#      tracked across lines, so a call split over several lines is still
#      "inside" until it closes.
#   2. A numeric literal after a drawing argument label—lineWidth:, duration:,
#      dash:, and so on—wherever it appears, and after spacing: unless it is 0.
#   3. A named color hue—.orange, Color.green—as an argument anywhere, and an
#      AppKit color, Color(nsColor:). Both are design values the same way a
#      number is. Palette holds the ones this app names; black and white are
#      exempt, being absolute rather than theme colors.
#   4. A numeric constant declared in a view, typed or not—let inset = 7.0,
#      let gap: CGFloat = 9—and a number converted in place, CGFloat(9) or
#      Double(9). Declaring one locally is how the second copy of a value
#      starts.
#   5. A semantic font—.title3, .callout, Font.caption, and the rest—and a
#      system font at a text size, .font(.system(size: TextSize.…)). Text
#      uses the Font helpers; an Image takes .system(size: IconSize.…).
#   6. .help(), which is banned in favor of hoverLabel.
#
# And across all of Sources, the two house rules DEVELOPING.md states:
#   7. A force unwrap. Errors surface as readable messages, so there is no
#      case for crashing on a nil. An implicitly unwrapped type in a
#      declaration or a parameter list is exempt: the ObjC bridge writes
#      `Selector!` for us. A value is never exempt, labeled or not.
#   8. A debug write: print(, fputs(, NSLog(, or FileHandle.standardError.
#      One of these shipped in a release build, on every appearance of a
#      picker, carrying the only force unwrap in the codebase—which is the
#      whole argument for this rule costing a millisecond. The smoke test is
#      exempt: printing is its interface.
#
# The two sanctioned literals, and the only two:
#   spacing: 0            structural "no gap", not a value off the scale
#   opacity(flag ? 1 : 0) fully on or fully off, not an alpha
#
# A line that is logic rather than design, and that one of these rules
# catches anyway, may carry `// check-style: allow, <why>` at its end. The
# reason is required, and every use should survive being read aloud in review.
#
# The check reads one file at a time with a small tokenizer, because a Swift
# parser is not worth writing for this. It fails loudly if it ever ends a file
# with parentheses still open, since that means it misread something.
#
# Run it directly, or let ./Scripts/make-app.sh run it before a release build.
set -euo pipefail
cd "$(dirname "$0")/.."

ROOT="Sources/StoryStamper/Views"

if [ ! -d "$ROOT" ]; then
    echo "check-style: $ROOT not found" >&2
    exit 2
fi

# Both passes always run, so one bad line does not hide the rest.
status=0

if perl -e '
use strict;
use warnings;

# Calls whose arguments end up on screen.
my %DRAWING_CALL = map { $_ => 1 } qw(
    .padding .frame .offset .position .cornerRadius .shadow .blur
    .scaleEffect .strokeBorder .stroke .border .inset .system .animation
    .opacity .lineSpacing .kerning .tracking .seconds .rotationEffect
    .brightness .contrast .saturation .hueRotation .minimumScaleFactor
    withAnimation StrokeStyle RoundedRectangle Color
);

# Argument labels that always name something drawn, wherever they appear.
my @DRAWING_LABELS = qw(
    lineWidth cornerRadius radius dash duration lineSpacing blurRadius every
);

my $LITERAL = qr/(?<![\w.])-?\d+(?:\.\d+)?/;
# Named hues, which belong in Palette. Black and white are deliberately absent.
my $HUES = qr/red|orange|yellow|green|mint|teal|cyan|blue|indigo|purple|pink|brown|gr[ae]y/;
# SwiftUI text styles, whose sizes fall off the TextSize scale.
my $SEMANTIC_FONTS = qr/largeTitle|title[23]?|headline|subheadline|body|callout|footnote|caption2?/;
my $ALLOW = qr{//\s*check-style:\s*allow\W+\w};
my $violations = 0;

my %reported;

# One line, one complaint. Several rules can catch the same literal, and three
# ways of saying "this line has a number in it" is not three problems.
sub report {
    my ($file, $number, $reason, $line) = @_;
    return if $reported{"$file:$number"}++;
    $line =~ s/^\s+//;
    print "$file:$number: $reason\n    $line\n";
    $violations++;
}

for my $file (@ARGV) {
    open my $handle, "<", $file or die "check-style: cannot read $file: $!\n";
    my $number = 0;
    # The calls still open at this point in the file, innermost last. A plain
    # parenthesis is pushed as an empty name so the closing one pops evenly.
    my @open;
    while (my $raw = <$handle>) {
        $number++;
        chomp $raw;
        my $line = $raw;
        my $allowed = $raw =~ $ALLOW;

        # Comments and string contents are prose, not values.
        $line =~ s{"(?:\\.|[^"\\])*"}{""}g;
        $line =~ s{(?<!:)//.*$}{};

        # opacity(flag ? 1 : 0) is on or off, not an alpha value.
        $line =~ s/(\.opacity\([^()]*\?\s*)1(\s*:\s*)0\b/$1ON$2OFF/g;

        # Rule 1: walk the tokens, keeping the open calls across lines.
        while ($line =~ /([A-Za-z_]\w*|\.[A-Za-z_]\w*|\.\d+|\d[\d_]*(?:\.\d+)?(?:[eE][-+]?\d+)?|[()])/g) {
            my $token = $1;
            if ($token eq "(") {
                push @open, "";
            } elsif ($token eq ")") {
                pop @open;
            } elsif ($token =~ /^\.?[A-Za-z_]/) {
                # A name directly followed by a parenthesis is a call.
                if ($line =~ /\G\(/gc) {
                    push @open, $token;
                }
            } elsif ($token =~ /^\d/) {
                my ($call) = grep { $DRAWING_CALL{$_} } reverse @open;
                if (defined $call && !$allowed) {
                    report($file, $number, "raw literal in $call(…)", $raw);
                }
            }
        }

        next if $allowed;

        # Rule 3. A named hue is a design value exactly like a number is, and
        # it has the same failure mode: the second opinion about which green
        # means "done" arrives as a literal in a view. The system semantics
        # (.primary, .secondary, .tint, accentColor) need no permission.
        #
        # Black and white are exempt. Over video they are absolute colors
        # rather than theme ones—a scrim is black because it is darkening
        # pixels, not because the interface is in light mode.
        if ($line =~ /(?<![\w.])Color\.($HUES)(?![\w])/
            || $line =~ /[(,:?]\s*\.($HUES)(?![\w])/) {
            report($file, $number, "named color .$1 in a view (use Palette)", $raw);
        }
        if ($line =~ /(?<![\w.])Color\(\s*nsColor\s*:/) {
            report($file, $number, "AppKit color in a view (name it in Palette)", $raw);
        }

        # Rule 5.
        if ($line =~ /(?:\.font\(\s*|\.system\(\s*|(?<![\w.])Font)\.($SEMANTIC_FONTS)(?![\w])/) {
            report($file, $number, "semantic font .$1 (use a Font helper)", $raw);
        }
        if ($line =~ /\.system\(\s*size\s*:\s*TextSize\./) {
            report($file, $number, "system font at a TextSize (use a Font helper; Images take IconSize)", $raw);
        }

        # Rule 6.
        if ($line =~ /\.help\(/) {
            report($file, $number, ".help() is banned (use hoverLabel)", $raw);
        }

        next unless $line =~ /\d/;

        # Rule 2.
        for my $label (@DRAWING_LABELS) {
            next unless $line =~ /(?<![\w.])$label\s*:\s*($LITERAL)/;
            report($file, $number, "raw literal after $label:", $raw);
            last;
        }

        if ($line =~ /(?<![\w.])spacing\s*:\s*($LITERAL)/ && $1 ne "0") {
            report($file, $number, "raw literal after spacing: (only 0 is allowed)", $raw);
        }

        # Rule 4.
        if ($line =~ /\b(?:let|var)\s+\w+\s*(?::\s*[\w.]+\s*)?=\s*-?\d/) {
            report($file, $number, "numeric constant declared in a view", $raw);
        }
        if ($line =~ /(?<![\w.])(CGFloat|Double)\(\s*-?\d/) {
            report($file, $number, "number converted to $1 in a view", $raw);
        }
    }
    close $handle;
    if (@open) {
        print "$file: check-style ended the file with parentheses still open, so it misread something. Fix the checker.\n";
        $violations++;
    }
}

if ($violations) {
    my $plural = $violations == 1 ? "line" : "lines";
    print "\ncheck-style: $violations $plural with raw design values. Add a named token to DesignSystem.swift and use it.\n";
    exit 1;
}
' $(find "$ROOT" -name "*.swift" | sort); then
    echo "check-style: no raw design values in $ROOT"
else
    status=1
fi

# The house rules, over everything. Cheap enough to be worth having: a debug
# write and a force unwrap reached a release build together once already.
if perl -e '
use strict;
use warnings;

my $TYPE = qr/[A-Z]\w*(?:\.[A-Z]\w*)*(?:<[^>]*>)?/;
my $violations = 0;

for my $file (@ARGV) {
    open my $handle, "<", $file or die "check-style: cannot read $file: $!\n";
    # Printing is what the smoke test is for.
    my $prints = $file =~ /SmokeTest\.swift$/;
    my $number = 0;
    while (my $raw = <$handle>) {
        $number++;
        chomp $raw;
        my $line = $raw;
        $line =~ s{"(?:\\.|[^"\\])*"}{""}g;
        $line =~ s{(?<!:)//.*$}{};

        # An implicitly unwrapped optional in a type position is the ObjC
        # bridge talking, not a decision anyone made: `Selector!`,
        # `NSWindow!`. Only declarations have type positions, so only a
        # declared name or a parameter list is exempt—never a value after
        # an argument label or a dictionary key.
        my $code = $line;
        $code =~ s/\b((?:let|var)\s+\w+)\s*:\s*$TYPE\s*!/$1/g;
        if ($code =~ /\b(?:func|init|subscript)\b/) {
            $code =~ s/(\w)\s*:\s*$TYPE\s*!/$1/g;
        }

        if ($code =~ /[\w\)\]]!(?!=)/) {
            (my $trimmed = $raw) =~ s/^\s+//;
            print "$file:$number: force unwrap\n    $trimmed\n";
            $violations++;
        }

        next if $prints;
        if ($line =~ /FileHandle\.standardError|\bPROBE\b|(?<![\w.])(?:print|fputs|NSLog)\s*\(/) {
            (my $trimmed = $raw) =~ s/^\s+//;
            print "$file:$number: debug write\n    $trimmed\n";
            $violations++;
        }
    }
    close $handle;
}

if ($violations) {
    my $plural = $violations == 1 ? "line" : "lines";
    print "\ncheck-style: $violations $plural break a house rule. See DEVELOPING.md.\n";
    exit 1;
}
' $(find Sources -name "*.swift" | sort); then
    echo "check-style: no force unwraps or debug writes in Sources"
else
    status=1
fi

exit "$status"
