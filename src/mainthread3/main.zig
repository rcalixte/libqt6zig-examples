const std = @import("std");
const qt6 = @import("libqt6zig");
const QApplication = qt6.QApplication;
const QMainWindow = qt6.QMainWindow;
const QWidget = qt6.QWidget;
const QVBoxLayout = qt6.QVBoxLayout;
const QListWidget = qt6.QListWidget;
const QPushButton = qt6.QPushButton;
const QVariant = qt6.QVariant;
const main_thread = qt6.main_thread;

const min_threads = 4;
const max_threads = 16;

pub fn main(init: std.process.Init) !void {
    const argv = try qt6.init(init.gpa, init.minimal.args);
    defer qt6.deinit(init.gpa, argv);
    var argc: i32 = @intCast(argv.len);
    const qapp: QApplication = .new(init.arena.allocator(), &argc, argv);
    defer qapp.delete();

    const row_count: u10 = @min(std.Thread.getCpuCount() catch min_threads, max_threads);

    // This will serve as our parent object. When we deallocate it, all the
    // children will be deallocated as well. Because this is not
    // allocated with memory visible to Zig, we need to be mindful of
    // memory leaks.
    const window = QMainWindow.new2();
    defer window.delete();

    window.setFixedSize2(250, 30 * row_count + 70);
    window.setWindowTitle("Qt 6 Main Thread Example");

    const widget = QWidget.new(window);
    const layout = QVBoxLayout.new(widget);
    window.setCentralWidget(widget);

    const list = QListWidget.new(widget);
    var buf: [32]u8 = undefined;
    layout.addWidget(list);

    for (0..row_count) |row| {
        const text = try std.mem.print(&buf, "Row {d}: 0", .{row});
        list.addItem(text);
    }

    var rows_array: [max_threads]u32 = @splat(0);
    const rows = rows_array[0..row_count];
    const group: std.Io.Group = .init;

    const button = QPushButton.new5("Start!", widget);
    button.onClicked(onClicked);
    layout.addWidget(button);

    var worker = Worker{
        .list = list,
        .rows = rows,
        .io = init.io,
        .group = group,
    };
    defer worker.stop();

    // Create a QVariant to store the pointer and use Qt's property system
    // to store it on the button
    const variant = QVariant.new7(@intFromPtr(&worker));
    defer variant.delete();

    _ = button.setProperty("buttonData", variant);

    window.show();

    _ = QApplication.exec();
}

fn onClicked(self: QPushButton) callconv(.c) void {
    const variant = self.property("buttonData");
    defer variant.delete();

    const ptr_val = variant.toLongLong();
    const worker: *Worker = @ptrFromInt(@as(usize, @intCast(ptr_val)));

    if (worker.running) {
        worker.stop();
        self.setText("Start!");
    } else {
        worker.running = true;
        worker.group.concurrent(worker.io, Worker.run, .{worker}) catch
            @panic("Failed to concurrently run data_ptr.worker");
        self.setText("Stop!");
    }
}

const Worker = struct {
    list: QListWidget,
    rows: []u32,
    running: bool = false,
    io: std.Io,
    group: std.Io.Group,

    fn run(self: *Worker) !void {
        const rng: std.Random.IoSource = .{ .io = self.io };
        const rand = rng.interface();

        while (self.running) {
            const row = rand.uintLessThan(usize, self.rows.len);
            self.rows[row] +%= 1;

            main_thread.async3(
                asyncUpdate,
                self.list.ptr,
                @ptrFromInt(row),
                @ptrFromInt(self.rows[row]),
            );
            try self.io.sleep(.fromMicroseconds(100), .awake);
        }
    }

    fn stop(self: *Worker) void {
        self.running = false;
        self.group.cancel(self.io);
    }

    fn asyncUpdate(arg1: ?*anyopaque, arg2: ?*anyopaque, arg3: ?*anyopaque) callconv(.c) void {
        const list = QListWidget{ .ptr = @ptrCast(arg1) };
        const row: i32 = @intCast(@intFromPtr(arg2));

        var buffer: [32]u8 = undefined;
        const text = std.mem.print(&buffer, "Row {d}: {d}", .{
            row,
            @intFromPtr(arg3),
        }) catch @panic("Failed to print");
        list.item(row).setText(text);
    }
};
