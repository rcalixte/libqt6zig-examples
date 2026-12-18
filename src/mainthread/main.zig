const std = @import("std");
const qt6 = @import("libqt6zig");
const QApplication = qt6.QApplication;
const QPushButton = qt6.QPushButton;
const QMainWindow = qt6.QMainWindow;
const QWidget = qt6.QWidget;
const QVBoxLayout = qt6.QVBoxLayout;
const QLabel = qt6.QLabel;
const qnamespace_enums = qt6.qnamespace_enums;
const QVariant = qt6.QVariant;
const main_thread = qt6.main_thread;

const min_threads = 2;
const max_threads = 16;

// Data for the button, attached via Qt's property system
const ButtonData = struct {
    counters: []Counter,
};

pub fn main(init: std.process.Init) !void {
    const argv = try qt6.init(init.gpa, init.minimal.args);
    defer qt6.deinit(init.gpa, argv);
    var argc: i32 = @intCast(argv.len);
    const qapp: QApplication = .new(init.arena.allocator(), &argc, argv);
    defer qapp.delete();

    const thread_count: u10 = @min(std.Thread.getCpuCount() catch min_threads, max_threads);

    // This will serve as our parent object. When we deallocate it, all the
    // children will be deallocated as well. Because this is not
    // allocated with memory visible to Zig, we need to be mindful of
    // memory leaks.
    const window = QMainWindow.new2();
    defer window.delete();

    window.setFixedSize2(250, 50 * (thread_count + 1));
    window.setWindowTitle("Qt 6 Main Thread Example");

    const widget = QWidget.new(window);
    const layout = QVBoxLayout.new(widget);
    window.setCentralWidget(widget);

    // Create a counter and state for each thread
    var counters_buf: [max_threads]Counter = undefined;
    const counters = counters_buf[0..thread_count];
    const group: std.Io.Group = .init;

    for (0..thread_count) |i| {
        const label = QLabel.new(widget);
        label.setAlignment(qnamespace_enums.AlignmentFlag.AlignCenter);
        label.setText("0 0");
        layout.addWidget(label);

        counters[i] = .{
            .label = label,
            .counter = 0,
            .io = init.io,
            .group = group,
        };
    }
    defer for (counters) |*counter|
        counter.stop();

    const button = QPushButton.new5("Start!", widget);
    button.onClicked(onClicked);
    layout.addWidget(button);

    var button_data = ButtonData{
        .counters = counters,
    };

    // Create a QVariant to store the pointer and use Qt's property system
    // to store it on the button
    const variant = QVariant.new7(@intFromPtr(&button_data));
    defer variant.delete();

    _ = button.setProperty("buttonData", variant);

    window.show();

    _ = QApplication.exec();
}

fn onClicked(self: QPushButton) callconv(.c) void {
    const variant = self.property("buttonData");
    defer variant.delete();

    const ptr_val = variant.toLongLong();
    const data_ptr: *ButtonData = @ptrFromInt(@as(usize, @intCast(ptr_val)));

    // Check if any counter is running
    const is_running = for (data_ptr.counters) |counter| {
        if (counter.running) break true;
    } else false;

    if (is_running) {
        // Stop all counters
        for (data_ptr.counters) |*counter|
            counter.stop();
        self.setText("Start!");
    } else {
        // Start all counters
        for (data_ptr.counters) |*counter| {
            counter.running = true;
            counter.group.concurrent(counter.io, Counter.run, .{counter}) catch
                @panic("Failed to concurrently run counter");
        }
        self.setText("Stop!");
    }
}

const Counter = struct {
    counter: u32,
    label: QLabel,
    running: bool = false,
    io: std.Io,
    group: std.Io.Group,
    buffer: [32]u8 = undefined,

    fn run(self: *Counter) !void {
        while (self.running) {
            main_thread.async(asyncUpdate, self);
            try self.io.sleep(.fromMicroseconds(100), .awake);
        }
    }

    fn stop(self: *Counter) void {
        self.running = false;
        self.group.cancel(self.io);
    }

    fn asyncUpdate(arg: ?*anyopaque) callconv(.c) void {
        const counter: *Counter = @ptrCast(@alignCast(arg));
        counter.counter +%= 1;
        const text = std.mem.print(&counter.buffer, "{d} {d}", .{
            counter.counter,
            std.Io.Clock.real.now(counter.io).toSeconds(),
        }) catch @panic("Failed to print");
        counter.label.setText(text);
    }
};
