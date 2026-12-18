const std = @import("std");
const qt6 = @import("libqt6zig");
const QApplication = qt6.QApplication;
const QPushButton = qt6.QPushButton;
const QMainWindow = qt6.QMainWindow;
const QWidget = qt6.QWidget;
const QVBoxLayout = qt6.QVBoxLayout;
const QProgressBar = qt6.QProgressBar;
const QVariant = qt6.QVariant;
const main_thread = qt6.main_thread;

const min_threads = 2;
const max_threads = 16;

// Data for the button, attached via Qt's property system
const ButtonData = struct {
    workers: []Worker,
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

    window.setFixedSize2(300, 40 * (thread_count + 1));
    window.setWindowTitle("Qt 6 Main Thread Example");

    const widget = QWidget.new(window);
    const layout = QVBoxLayout.new(widget);
    window.setCentralWidget(widget);

    // Create a progress bar and worker state for each thread
    var workers_buf: [max_threads]Worker = undefined;
    const workers = workers_buf[0..thread_count];
    const group: std.Io.Group = .init;

    for (0..thread_count) |i| {
        const bar = QProgressBar.new(widget);
        bar.setRange(0, 100);
        bar.setValue(0);
        layout.addWidget(bar);

        workers[i] = .{
            .bar = bar,
            .delay = 15_000 + @as(i18, @intCast(i)) * 5_000,
            .io = init.io,
            .group = group,
        };
    }
    defer for (workers) |*worker|
        worker.stop();

    const button = QPushButton.new5("Start!", widget);
    button.onClicked(onClicked);
    layout.addWidget(button);

    var button_data = ButtonData{
        .workers = workers,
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

    // Check if any worker is running
    const is_running = for (data_ptr.workers) |worker| {
        if (worker.running) break true;
    } else false;

    if (is_running) {
        // Stop all workers
        for (data_ptr.workers) |*worker|
            worker.stop();
        self.setText("Start!");
    } else {
        // Start all workers
        for (data_ptr.workers) |*worker| {
            worker.running = true;
            worker.group.concurrent(worker.io, Worker.run, .{worker}) catch
                @panic("Failed to concurrently run worker");
        }
        self.setText("Stop!");
    }
}

const Worker = struct {
    bar: QProgressBar,
    progress: u7 = 0,
    delay: i18,
    running: bool = false,
    io: std.Io,
    group: std.Io.Group,

    fn run(self: *Worker) !void {
        while (self.running) {
            self.progress = (self.progress + 1) % 101;
            main_thread.async2(asyncUpdate, self, @ptrFromInt(self.progress));
            try self.io.sleep(.fromMicroseconds(self.delay), .awake);
        }
    }

    fn stop(self: *Worker) void {
        self.running = false;
        self.group.cancel(self.io);
    }

    fn asyncUpdate(arg1: ?*anyopaque, arg2: ?*anyopaque) callconv(.c) void {
        const worker: *Worker = @ptrCast(@alignCast(arg1));
        worker.bar.setValue(@intCast(@intFromPtr(arg2)));
    }
};
