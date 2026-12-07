//! The cartridge picker of the terminal UI: the cartridges on a page per
//! platform, four to a row, as tiles shaped like the browser page's
//! cartridges, with the platforms as tabs above them and the chosen game's
//! authors and keys below. The arrows move from tile to tile and, past a
//! page's edge, onto the next page; Tab turns to the next platform.

const Picker = @This();

const std = @import("std");
const chip8 = @import("chip8");
const cartridges = @import("cartridges");
const vaxis = @import("vaxis");

/// Tiles in a row.
const columns = 4;

/// One page of the picker: a platform and its cartridges, which
/// `cartridges.all` lists shelf by shelf, so they are a run of it.
const Shelf = struct {
    /// The tab's text: the platform's name and how many cartridges it has.
    tab: []const u8,
    /// The index in `cartridges.all` of the shelf's first cartridge.
    first: usize,
    /// How many cartridges the shelf holds.
    count: usize,
};

/// The platforms' names, in the order of `chip8.Platform`, as the page
/// names them.
const platform_names = [_][]const u8{ "CHIP-8", "SUPER-CHIP", "XO-CHIP" };

/// A shelf for each platform, in the order of `chip8.Platform`.
const shelves: [platform_names.len]Shelf = blk: {
    var result: [platform_names.len]Shelf = undefined;
    var first: usize = 0;
    for (&result, platform_names, 0..) |*shelf, name, platform| {
        var count: usize = 0;
        while (first + count < cartridges.all.len and
            @backingInt(cartridges.all[first + count].platform) == platform) count += 1;
        shelf.* = .{ .tab = std.fmt.comptimePrint(" {s} · {d} ", .{ name, count }), .first = first, .count = count };
        first += count;
    }
    break :blk result;
};

/// The cartridges' titles in capitals, as the page's labels show them.
const titles: [cartridges.all.len][]const u8 = blk: {
    var result: [cartridges.all.len][]const u8 = undefined;
    for (cartridges.all, &result) |cartridge, *title| {
        var capitals: [cartridge.title.len]u8 = undefined;
        _ = std.ascii.upperString(&capitals, cartridge.title);
        const final = capitals;
        title.* = &final;
    }
    break :blk result;
};

/// The page shown, by its platform's place in `chip8.Platform`.
shelf: usize = 0,
/// The chosen cartridge's place on its shelf.
spot: usize = 0,

/// The chosen cartridge's index in `cartridges.all` and `cartridges.roms`.
pub fn chosen(self: Picker) usize {
    return shelves[self.shelf].first + self.spot;
}

/// Where a key moves the choice.
pub const Move = enum { left, right, up, down, next_shelf, previous_shelf };

/// Moves the choice. Left and right past a row's ends turn to the page
/// before or after, onto the same row; up and down stay on the page.
pub fn move(self: *Picker, direction: Move) void {
    const count = shelves[self.shelf].count;
    const column = self.spot % columns;
    const row = self.spot / columns;
    switch (direction) {
        .left => if (column > 0) {
            self.spot -= 1;
        } else {
            self.turn(shelves.len - 1, row * columns + columns - 1);
        },
        .right => if (column < columns - 1 and self.spot + 1 < count) {
            self.spot += 1;
        } else {
            self.turn(1, row * columns);
        },
        .up => if (row > 0) {
            self.spot -= columns;
        },
        // Onto the next row's last tile when the row is shorter.
        .down => if (row < (count - 1) / columns) {
            self.spot = @min(self.spot + columns, count - 1);
        },
        .next_shelf => self.turn(1, self.spot),
        .previous_shelf => self.turn(shelves.len - 1, self.spot),
    }
}

/// Turns `step` pages on, past the last back to the first, and chooses the
/// cartridge at `spot` there, or the last one if the page holds fewer.
fn turn(self: *Picker, step: usize, spot: usize) void {
    self.shelf = (self.shelf + step) % shelves.len;
    self.spot = @min(spot, shelves[self.shelf].count - 1);
}

/// Where the parts of the picker go: one layout for the 128x32 cells inside
/// the console's frame, one for the 64x16 of a small terminal.
const Layout = struct {
    tabs_row: u16,
    /// The top left corner of the first tile.
    left: u16,
    top: u16,
    tile_width: u16,
    tile_height: u16,
    /// The cells between two tiles, room for the frame of the chosen one.
    gap_x: u16,
    gap_y: u16,
    /// The label's rows, from the tile's second row on.
    label_rows: u16,
    /// Whether the label names the authors under the title.
    authors_on_label: bool,
    /// The row of the three dots and, on XO-CHIP, the palette.
    foot_row: u16,
    /// The cells each colour of an XO-CHIP palette takes.
    swatch_width: u16,
    /// Where the chosen game's title, authors and keys start.
    info_row: u16,
};

const large: Layout = .{
    .tabs_row = 2,
    .left = 5,
    .top = 6,
    .tile_width = 28,
    .tile_height = 7,
    .gap_x = 2,
    .gap_y = 2,
    .label_rows = 3,
    .authors_on_label = true,
    .foot_row = 5,
    .swatch_width = 2,
    .info_row = 25,
};

const small: Layout = .{
    .tabs_row = 0,
    .left = 1,
    .top = 2,
    .tile_width = 14,
    .tile_height = 4,
    .gap_x = 2,
    .gap_y = 1,
    .label_rows = 2,
    .authors_on_label = false,
    .foot_row = 3,
    .swatch_width = 1,
    .info_row = 12,
};

/// The page's colours: the shells take `CARTRIDGE_COLORS` of main.js in
/// turn, the labels are the keycaps' cream with the console's ink, and the
/// chosen tile is framed in the console's amber.
const shell_colors = [_]u24{ 0x3f88c5, 0xf2c14e, 0x4c9f70, 0x9b5de5, 0xe4572e };
const cream: vaxis.Color = .rgbFromUint(0xefe6d2);
const ink: vaxis.Color = .rgbFromUint(0x2a2320);
const muted: vaxis.Color = .rgbFromUint(0x5c5249);
const amber: vaxis.Color = .rgbFromUint(0xffbf47);

/// Draws the picker into `win`, the inside of the console's frame: 128x32
/// cells, or 64x16 in a small terminal, which gets smaller tiles. A
/// `monochrome` terminal, one with NO_COLOR set, gets what the colours draw
/// redrawn with characters.
pub fn draw(self: Picker, win: vaxis.Window, monochrome: bool) void {
    const layout = if (win.width >= 128) large else small;
    drawTabs(win, layout, self.shelf, monochrome);

    const shelf = shelves[self.shelf];
    for (0..shelf.count) |spot| {
        const x = layout.left + @as(u16, @intCast(spot % columns)) * (layout.tile_width + layout.gap_x);
        const y = layout.top + @as(u16, @intCast(spot / columns)) * (layout.tile_height + layout.gap_y);
        drawTile(win, layout, x, y, shelf.first + spot, shell_colors[spot % shell_colors.len], monochrome);
        // The chosen tile's frame sits in the gaps around it.
        if (spot == self.spot) drawBox(win, x - 1, y - 1, layout.tile_width + 2, layout.tile_height + 2, heavy, .{ .fg = amber });
    }

    // The chosen game: its title and authors, then the keys it reads.
    const index = self.chosen();
    const cartridge = cartridges.all[index];
    const info = win.child(.{
        .x_off = layout.left,
        .y_off = layout.info_row,
        .width = win.width - 2 * layout.left,
        .height = win.height - layout.info_row,
    });
    _ = info.print(&.{
        .{ .text = titles[index], .style = .{ .bold = true } },
        .{ .text = "   by " },
        .{ .text = cartridge.authors },
    }, .{ .wrap = .none });
    _ = info.printSegment(.{ .text = cartridge.keys }, .{ .row_offset = 1, .wrap = .word });
}

/// The platforms' tabs, centred, the shown one in amber, or in reverse
/// video on a `monochrome` terminal.
fn drawTabs(win: vaxis.Window, layout: Layout, shown: usize, monochrome: bool) void {
    const gap = 2;
    var width: usize = gap * (shelves.len - 1);
    for (shelves) |shelf| width += vaxis.gwidth.gwidth(shelf.tab, .unicode);
    var col: u16 = @intCast((win.width - width) / 2);
    for (shelves, 0..) |shelf, index| {
        const style: vaxis.Style = if (index == shown) .{ .fg = ink, .bg = amber, .bold = true, .reverse = monochrome } else .{};
        const end = win.printSegment(.{ .text = shelf.tab, .style = style }, .{
            .row_offset = layout.tabs_row,
            .col_offset = col,
            .wrap = .none,
        });
        col = end.col + gap;
    }
}

/// One cartridge's tile with its top left corner at `x`, `y`: a shell in
/// `shell` with a narrower lip on top, a cream label with the title, and a
/// foot with three dots and, on XO-CHIP, the four colours of its palette.
/// A `monochrome` terminal gets the label's text inside an outline instead,
/// since shell and label are drawn with colours alone.
fn drawTile(win: vaxis.Window, layout: Layout, x: u16, y: u16, index: usize, shell: u24, monochrome: bool) void {
    const width = layout.tile_width;
    const shell_color: vaxis.Color = .rgbFromUint(shell);
    if (monochrome) {
        drawBox(win, x, y, width, layout.tile_height, rounded, .{});
    } else {
        // The lip: the lower half of the top row, two cells in from each side.
        for (2..width - 2) |dx| {
            win.writeCell(x + @as(u16, @intCast(dx)), y, .{
                .char = .{ .grapheme = "▄", .width = 1 },
                .style = .{ .fg = shell_color },
            });
        }
        for (1..layout.tile_height) |dy| {
            for (0..width) |dx| {
                win.writeCell(x + @as(u16, @intCast(dx)), y + @as(u16, @intCast(dy)), .{ .style = .{ .bg = shell_color } });
            }
        }
    }

    // The label, one cell in from each side of the shell.
    const label = win.child(.{
        .x_off = x + 1,
        .y_off = y + 1,
        .width = width - 2,
        .height = layout.label_rows,
    });
    if (!monochrome) label.fill(.{ .style = .{ .bg = cream } });
    var lines: [2][]const u8 = undefined;
    const title_rows: u16 = if (layout.authors_on_label) 1 else layout.label_rows;
    const count = wrap(titles[index], width - 3, lines[0..title_rows]);
    for (lines[0..count], 0..) |line, row| {
        _ = label.printSegment(.{ .text = line, .style = .{ .fg = ink, .bg = cream, .bold = true } }, .{
            .row_offset = @intCast(row),
            .col_offset = 1,
            .wrap = .none,
        });
    }
    if (layout.authors_on_label) {
        _ = label.printSegment(.{ .text = cartridges.all[index].authors, .style = .{ .fg = muted, .bg = cream } }, .{
            .row_offset = 1,
            .col_offset = 1,
            .wrap = .none,
        });
    }

    // The foot: three dots on the left, the palette on the right. In
    // monochrome the palette has nothing to show, and a foot on the
    // outline's bottom edge, as in the small layout, would break it.
    if (monochrome and layout.foot_row == layout.tile_height - 1) return;
    const foot = y + layout.foot_row;
    for (1..4) |dx| {
        win.writeCell(x + @as(u16, @intCast(dx)), foot, .{
            .char = .{ .grapheme = "▪", .width = 1 },
            .style = .{ .fg = ink, .bg = shell_color },
        });
    }
    if (monochrome) return;
    if (cartridges.all[index].colors) |colors| {
        const start = x + width - 2 - 4 * layout.swatch_width;
        for (colors, 0..) |color, swatch| {
            for (0..layout.swatch_width) |dx| {
                const col = start + @as(u16, @intCast(swatch)) * layout.swatch_width + @as(u16, @intCast(dx));
                win.writeCell(col, foot, .{ .style = .{ .bg = .rgbFromUint(color) } });
            }
        }
    }
}

/// The characters of a box: its corners top left, top right, bottom left and
/// bottom right, then its horizontal and vertical lines.
const BoxGlyphs = [6][]const u8;
/// For the chosen tile's frame.
const heavy: BoxGlyphs = .{ "┏", "┓", "┗", "┛", "━", "┃" };
/// For a tile's outline in monochrome.
const rounded: BoxGlyphs = .{ "╭", "╮", "╰", "╯", "─", "│" };

/// A box of `width` by `height` cells with its top left corner at `x`, `y`,
/// drawn in `glyphs` and `style`; the cells inside are left as they are.
fn drawBox(win: vaxis.Window, x: u16, y: u16, width: u16, height: u16, glyphs: BoxGlyphs, style: vaxis.Style) void {
    const right = x + width - 1;
    const bottom = y + height - 1;
    for (x + 1..right) |col| {
        win.writeCell(@intCast(col), y, .{ .char = .{ .grapheme = glyphs[4], .width = 1 }, .style = style });
        win.writeCell(@intCast(col), bottom, .{ .char = .{ .grapheme = glyphs[4], .width = 1 }, .style = style });
    }
    for (y + 1..bottom) |row| {
        win.writeCell(x, @intCast(row), .{ .char = .{ .grapheme = glyphs[5], .width = 1 }, .style = style });
        win.writeCell(right, @intCast(row), .{ .char = .{ .grapheme = glyphs[5], .width = 1 }, .style = style });
    }
    win.writeCell(x, y, .{ .char = .{ .grapheme = glyphs[0], .width = 1 }, .style = style });
    win.writeCell(right, y, .{ .char = .{ .grapheme = glyphs[1], .width = 1 }, .style = style });
    win.writeCell(x, bottom, .{ .char = .{ .grapheme = glyphs[2], .width = 1 }, .style = style });
    win.writeCell(right, bottom, .{ .char = .{ .grapheme = glyphs[3], .width = 1 }, .style = style });
}

/// Splits `text` at its spaces into lines of at most `width` characters,
/// filling `lines` and returning how many it used. A word longer than
/// `width` takes a line of its own; text past the last line is left out.
fn wrap(text: []const u8, width: usize, lines: [][]const u8) usize {
    var count: usize = 0;
    // The line being filled runs from `start` to the end of its last word.
    var start: usize = 0;
    var end: usize = 0;
    var words = std.mem.tokenizeScalar(u8, text, ' ');
    while (words.next()) |word| {
        const word_end = words.index;
        const word_start = word_end - word.len;
        if (end > start and word_end - start > width) {
            if (count == lines.len) return count;
            lines[count] = text[start..end];
            count += 1;
            start = word_start;
        } else if (end == start) {
            start = word_start;
        }
        end = word_end;
    }
    if (end > start and count < lines.len) {
        lines[count] = text[start..end];
        count += 1;
    }
    return count;
}

const testing = std.testing;

test "the shelves split the cartridges by platform" {
    var total: usize = 0;
    for (shelves, 0..) |shelf, platform| {
        try testing.expect(shelf.count > 0);
        for (cartridges.all[shelf.first..][0..shelf.count]) |cartridge| {
            try testing.expectEqual(platform, @backingInt(cartridge.platform));
        }
        total += shelf.count;
    }
    try testing.expectEqual(cartridges.all.len, total);
}

test "the arrows move along a page and turn to the next one past its edge" {
    var picker: Picker = .{};
    picker.move(.right);
    try testing.expectEqual(@as(usize, 1), picker.spot);
    picker.move(.down);
    try testing.expectEqual(@as(usize, 5), picker.spot);
    picker.move(.up);
    picker.move(.up);
    try testing.expectEqual(@as(usize, 1), picker.spot);

    // Past the right end of the first row: the next page, its first column.
    picker.spot = columns - 1;
    picker.move(.right);
    try testing.expectEqual(@as(usize, 1), picker.shelf);
    try testing.expectEqual(@as(usize, 0), picker.spot);
    // Back past the left end: the last column of the page before.
    picker.move(.left);
    try testing.expectEqual(@as(usize, 0), picker.shelf);
    try testing.expectEqual(@as(usize, columns - 1), picker.spot);
    // Past the left end of the first page: round to the last page.
    picker.spot = 0;
    picker.move(.left);
    try testing.expectEqual(shelves.len - 1, picker.shelf);
}

test "a choice past a shorter page or row lands on its last cartridge" {
    // The SUPER-CHIP page holds five: four on the first row, one below.
    var picker: Picker = .{ .shelf = 1, .spot = 3 };
    picker.move(.down);
    try testing.expectEqual(@as(usize, 4), picker.spot);
    picker.move(.down);
    try testing.expectEqual(@as(usize, 4), picker.spot);
    // The last cartridge of a row ends it: right turns the page.
    picker.move(.right);
    try testing.expectEqual(@as(usize, 2), picker.shelf);
    try testing.expectEqual(@as(usize, 4), picker.spot);

    picker = .{ .shelf = 0, .spot = 7 };
    picker.move(.next_shelf);
    try testing.expectEqual(@as(usize, 1), picker.shelf);
    try testing.expectEqual(shelves[1].count - 1, picker.spot);
    try testing.expectEqual(shelves[1].first + shelves[1].count - 1, picker.chosen());
}

test wrap {
    var lines: [2][]const u8 = undefined;
    try testing.expectEqual(@as(usize, 2), wrap("INTO THE GARLICSCAPE", 11, &lines));
    try testing.expectEqualStrings("INTO THE", lines[0]);
    try testing.expectEqualStrings("GARLICSCAPE", lines[1]);
    try testing.expectEqual(@as(usize, 1), wrap("SNAKE", 11, &lines));
    try testing.expectEqualStrings("SNAKE", lines[0]);
    // More than fits: the lines it has room for.
    try testing.expectEqual(@as(usize, 1), wrap("EATY THE ALIEN", 5, lines[0..1]));
    try testing.expectEqualStrings("EATY", lines[0]);
}
