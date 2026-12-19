// KCP (reliable UDP) implementation for the gameserver transport.
//
// Ported to Zig from `kcp.py` in the repo root, which is a Python port of the
// ikcp algorithm by "Mero" (licensed GPL-3.0)
// This file is therefore a derivative work of that GPL-3.0 source.
//
// The wire header carries an extra leading u32 compared to vanilla ikcp:
// the conversation is split into a (conv, token) pair, so the header is
// 28 bytes (`<IIBBHIIII`). All header fields are little-endian.

const std = @import("std");
const Allocator = std.mem.Allocator;

const Self = @This();

pub const IKCP_RTO_NDL: u32 = 30;
pub const IKCP_RTO_MIN: u32 = 100;
pub const IKCP_RTO_DEF: u32 = 200;
pub const IKCP_RTO_MAX: u32 = 60000;
pub const IKCP_CMD_PUSH: u8 = 81;
pub const IKCP_CMD_ACK: u8 = 82;
pub const IKCP_CMD_WASK: u8 = 83;
pub const IKCP_CMD_WINS: u8 = 84;
pub const IKCP_ASK_SEND: u32 = 1;
pub const IKCP_ASK_TELL: u32 = 2;
pub const IKCP_WND_SND: u32 = 32;
pub const IKCP_WND_RCV: u32 = 128;
pub const IKCP_MTU_DEF: u32 = 1400;
pub const IKCP_INTERVAL: u32 = 100;
pub const IKCP_DEADLINK: u32 = 20;
pub const IKCP_THRESH_INIT: u32 = 2;
pub const IKCP_THRESH_MIN: u32 = 2;
pub const IKCP_PROBE_INIT: u32 = 7000;
pub const IKCP_PROBE_LIMIT: u32 = 120000;
pub const IKCP_FASTACK_LIMIT: u32 = 5;

pub const IKCP_OVERHEAD: usize = 28;

pub const OutputFn = *const fn (ctx: *anyopaque, data: []const u8) void;

/// Signed time difference, mirroring ikcp's `_itimediff`.
inline fn timediff(later: u32, earlier: u32) i64 {
    return @as(i64, later) - @as(i64, earlier);
}

const Segment = struct {
    conv: u32 = 0,
    token: u32 = 0,
    cmd: u8 = 0,
    frg: u8 = 0,
    wnd: u16 = 0,
    ts: u32 = 0,
    sn: u32 = 0,
    una: u32 = 0,
    resendts: u32 = 0,
    rto: u32 = 0,
    fastack: u32 = 0,
    xmit: u32 = 0,
    data: []u8 = &.{}, // owned

    fn encodeInto(self: *const Segment, out: []u8) void {
        std.mem.writeInt(u32, out[0..4], self.conv, .little);
        std.mem.writeInt(u32, out[4..8], self.token, .little);
        out[8] = self.cmd;
        out[9] = self.frg;
        std.mem.writeInt(u16, out[10..12], self.wnd, .little);
        std.mem.writeInt(u32, out[12..16], self.ts, .little);
        std.mem.writeInt(u32, out[16..20], self.sn, .little);
        std.mem.writeInt(u32, out[20..24], self.una, .little);
        std.mem.writeInt(u32, out[24..28], @intCast(self.data.len), .little);
    }
};

const Ack = struct { sn: u32, ts: u32 };

pub const KcpError = error{
    DataTooShort,
    WrongSession,
    UnknownCmd,
    BufferTooLong,
};

allocator: Allocator,
conv: u32,
token: u32,

output_ctx: *anyopaque,
output_fn: OutputFn,

snd_una: u32 = 0,
snd_nxt: u32 = 0,
rcv_nxt: u32 = 0,

ts_probe: u32 = 0,
probe_wait: u32 = 0,

snd_wnd: u32 = IKCP_WND_SND,
rcv_wnd: u32 = IKCP_WND_RCV,
rmt_wnd: u32 = IKCP_WND_RCV,

cwnd: u32 = 0,
incr: u32 = 0,
probe: u32 = 0,

mtu: u32 = IKCP_MTU_DEF,
mss: u32 = IKCP_MTU_DEF - @as(u32, @intCast(IKCP_OVERHEAD)),
stream: bool = false,

snd_buf: std.ArrayList(Segment),
rcv_buf: std.ArrayList(Segment),
rcv_queue: std.ArrayList(Segment),
snd_queue: std.ArrayList(Segment),
acklist: std.ArrayList(Ack),

state: i32 = 0,

rx_srtt: u32 = 0,
rx_rttval: u32 = 0,
rx_rto: u32 = IKCP_RTO_DEF,
rx_minrto: u32 = IKCP_RTO_MIN,

current: u32 = 0,
interval: u32 = IKCP_INTERVAL,
ts_flush: u32 = IKCP_INTERVAL,
nodelay: u32 = 0,
updated: bool = false,

ssthresh: u32 = IKCP_THRESH_INIT,
fastresend: u32 = 0,
fastlimit: u32 = IKCP_FASTACK_LIMIT,
nocwnd: bool = false,
xmit: u32 = 0,
dead_link: u32 = IKCP_DEADLINK,

use_fastack_conserve: bool = false,

/// scratch buffer used while assembling output datagrams (sized to mtu)
buffer: []u8,

pub fn init(allocator: Allocator, conv: u32, token: u32, output_ctx: *anyopaque, output_fn: OutputFn) !Self {
    const mtu = IKCP_MTU_DEF;
    return .{
        .allocator = allocator,
        .conv = conv,
        .token = token,
        .output_ctx = output_ctx,
        .output_fn = output_fn,
        .snd_buf = std.ArrayList(Segment).init(allocator),
        .rcv_buf = std.ArrayList(Segment).init(allocator),
        .rcv_queue = std.ArrayList(Segment).init(allocator),
        .snd_queue = std.ArrayList(Segment).init(allocator),
        .acklist = std.ArrayList(Ack).init(allocator),
        .buffer = try allocator.alloc(u8, mtu),
    };
}

pub fn deinit(self: *Self) void {
    for (self.snd_buf.items) |seg| self.allocator.free(seg.data);
    for (self.rcv_buf.items) |seg| self.allocator.free(seg.data);
    for (self.rcv_queue.items) |seg| self.allocator.free(seg.data);
    for (self.snd_queue.items) |seg| self.allocator.free(seg.data);
    self.snd_buf.deinit();
    self.rcv_buf.deinit();
    self.rcv_queue.deinit();
    self.snd_queue.deinit();
    self.acklist.deinit();
    self.allocator.free(self.buffer);
}

fn output(self: *Self, data: []const u8) void {
    if (data.len == 0) return;
    self.output_fn(self.output_ctx, data);
}

fn parseUna(self: *Self, una: u32) void {
    while (self.snd_buf.items.len > 0) {
        const seg = self.snd_buf.items[0];
        if (timediff(seg.sn, una) >= 0) break;
        self.allocator.free(seg.data);
        _ = self.snd_buf.orderedRemove(0);
    }
}

fn shrinkBuf(self: *Self) void {
    self.snd_una = if (self.snd_buf.items.len > 0) self.snd_buf.items[0].sn else self.snd_nxt;
}

fn updateAck(self: *Self, rtt: u32) void {
    if (self.rx_srtt == 0) {
        self.rx_srtt = rtt;
        self.rx_rttval = rtt / 2;
    } else {
        const delta: u32 = if (rtt > self.rx_srtt) rtt - self.rx_srtt else self.rx_srtt - rtt;
        self.rx_rttval = (3 * self.rx_rttval + delta) / 4;
        const srtt = (7 * self.rx_srtt + rtt) / 8;
        self.rx_srtt = @max(srtt, 1);
    }
    const rto = self.rx_srtt + @max(self.interval, 4 * self.rx_rttval);
    self.rx_rto = @min(@max(self.rx_minrto, rto), IKCP_RTO_MAX);
}

fn parseAck(self: *Self, sn: u32) void {
    if (timediff(self.snd_una, sn) > 0 or timediff(self.snd_nxt, sn) <= 0) return;

    for (self.snd_buf.items, 0..) |seg, i| {
        if (sn == seg.sn) {
            self.allocator.free(seg.data);
            _ = self.snd_buf.orderedRemove(i);
            break;
        }
        if (timediff(seg.sn, sn) > 0) break;
    }
}

fn moveBuf(self: *Self) !void {
    while (self.rcv_buf.items.len > 0) {
        const seg = self.rcv_buf.items[0];
        if (seg.sn != self.rcv_nxt or self.rcv_queue.items.len >= self.rcv_wnd) break;
        try self.rcv_queue.ensureUnusedCapacity(1);
        self.rcv_nxt += 1;
        self.rcv_queue.appendAssumeCapacity(self.rcv_buf.orderedRemove(0));
    }
}

fn parseData(self: *Self, newseg: Segment) !void {
    if (timediff(newseg.sn, self.rcv_nxt +% self.rcv_wnd) >= 0 or
        timediff(newseg.sn, self.rcv_nxt) < 0)
    {
        self.allocator.free(newseg.data);
        return;
    }

    var repeat = false;
    var new_index: usize = self.rcv_buf.items.len;

    var i: usize = self.rcv_buf.items.len;
    while (i > 0) {
        i -= 1;
        const seg = self.rcv_buf.items[i];
        if (seg.sn == newseg.sn) {
            repeat = true;
            break;
        }
        if (seg.sn < newseg.sn) break;
        new_index -= 1;
    }

    if (!repeat) {
        try self.rcv_buf.insert(new_index, newseg);
    } else {
        self.allocator.free(newseg.data);
    }

    try self.moveBuf();
}

fn parseFastack(self: *Self, sn: u32, ts: u32) void {
    if (timediff(self.snd_una, sn) > 0 or timediff(self.snd_nxt, sn) <= 0) return;

    for (self.snd_buf.items) |*seg| {
        if (timediff(seg.sn, sn) > 0) break;
        if (sn != seg.sn and (self.use_fastack_conserve or seg.ts <= ts)) {
            seg.fastack += 1;
        }
    }
}

pub fn input(self: *Self, data_in: []const u8) !void {
    if (data_in.len < IKCP_OVERHEAD) return KcpError.DataTooShort;

    var data = data_in;
    var maxack: u32 = 0;
    var latest_ts: u32 = 0;
    var flag = false;
    const prev_una = self.snd_una;

    while (data.len >= IKCP_OVERHEAD) {
        const conv = std.mem.readInt(u32, data[0..4], .little);
        const token = std.mem.readInt(u32, data[4..8], .little);
        const cmd = data[8];
        const frg = data[9];
        const wnd = std.mem.readInt(u16, data[10..12], .little);
        const ts = std.mem.readInt(u32, data[12..16], .little);
        const sn = std.mem.readInt(u32, data[16..20], .little);
        const una = std.mem.readInt(u32, data[20..24], .little);
        const len = std.mem.readInt(u32, data[24..28], .little);

        if (data.len < IKCP_OVERHEAD + len) return KcpError.DataTooShort;

        if (conv != self.conv or token != self.token) return KcpError.WrongSession;

        if (cmd != IKCP_CMD_PUSH and cmd != IKCP_CMD_ACK and cmd != IKCP_CMD_WASK and cmd != IKCP_CMD_WINS) {
            return KcpError.UnknownCmd;
        }

        self.rmt_wnd = wnd;
        self.parseUna(una);
        self.shrinkBuf();

        if (cmd == IKCP_CMD_ACK) {
            const diff = timediff(self.current, ts);
            if (diff >= 0) self.updateAck(@intCast(diff));
            self.parseAck(sn);
            self.shrinkBuf();

            if (!flag) {
                flag = true;
                maxack = sn;
                latest_ts = ts;
            } else if (timediff(maxack, sn) < 0 and (self.use_fastack_conserve or timediff(latest_ts, ts) > 0)) {
                maxack = sn;
                latest_ts = ts;
            }
        } else if (cmd == IKCP_CMD_PUSH) {
            if (timediff(self.rcv_nxt + self.rcv_wnd, sn) > 0) {
                try self.acklist.append(.{ .sn = sn, .ts = ts });
                if (timediff(self.rcv_nxt, sn) <= 0) {
                    const payload = try self.allocator.alloc(u8, len);
                    @memcpy(payload, data[IKCP_OVERHEAD .. IKCP_OVERHEAD + len]);
                    const seg = Segment{
                        .conv = conv,
                        .token = token,
                        .cmd = cmd,
                        .frg = frg,
                        .wnd = wnd,
                        .ts = ts,
                        .sn = sn,
                        .una = una,
                        .data = payload,
                    };
                    try self.parseData(seg);
                }
            }
        } else if (cmd == IKCP_CMD_WASK) {
            self.probe |= IKCP_ASK_TELL;
        }

        data = data[IKCP_OVERHEAD + len ..];
    }

    if (flag) self.parseFastack(maxack, latest_ts);

    if (timediff(self.snd_una, prev_una) > 0 and self.cwnd < self.rmt_wnd) {
        const mss = self.mss;
        if (self.cwnd < self.ssthresh) {
            self.cwnd += 1;
            self.incr += mss;
        } else {
            if (self.incr < mss) self.incr = mss;
            self.incr += (mss * mss) / self.incr + mss / 16;
            if ((self.cwnd + 1) * mss <= self.incr) {
                self.cwnd = if (mss > 0) (self.incr + mss - 1) / mss else 1;
            }
        }
        if (self.cwnd > self.rmt_wnd) {
            self.cwnd = self.rmt_wnd;
            self.incr = self.rmt_wnd * mss;
        }
    }
}

fn peeksize(self: *Self) i64 {
    if (self.rcv_queue.items.len == 0) return -1;

    const seg = self.rcv_queue.items[0];
    if (seg.frg == 0) return @intCast(seg.data.len);
    if (self.rcv_queue.items.len < @as(usize, seg.frg) + 1) return -1;

    var length: usize = 0;
    for (self.rcv_queue.items) |s| {
        length += s.data.len;
        if (s.frg == 0) break;
    }
    return @intCast(length);
}

/// Reassemble and return the next complete message, or null if none is ready.
/// Caller owns the returned slice and must free it with the same allocator.
pub fn recv(self: *Self) !?[]u8 {
    if (self.rcv_queue.items.len == 0) return null;

    const size = self.peeksize();
    if (size < 0) return null;

    const recover = self.rcv_queue.items.len >= self.rcv_wnd;

    var out = try self.allocator.alloc(u8, @intCast(size));
    var off: usize = 0;
    while (self.rcv_queue.items.len > 0) {
        const seg = self.rcv_queue.orderedRemove(0);
        @memcpy(out[off .. off + seg.data.len], seg.data);
        off += seg.data.len;
        const last = seg.frg == 0;
        self.allocator.free(seg.data);
        if (last) break;
    }

    try self.moveBuf();

    if (self.rcv_queue.items.len < self.rcv_wnd and recover) {
        self.probe |= IKCP_ASK_TELL;
    }

    return out;
}

/// Queue `data` for reliable delivery (message mode).
pub fn send(self: *Self, data_in: []const u8) !void {
    std.debug.assert(self.mss > 0);

    var data = data_in;

    var count: usize = if (data.len > self.mss)
        (data.len + self.mss - 1) / self.mss
    else
        1;
    if (count >= IKCP_WND_RCV) return KcpError.BufferTooLong;
    if (count == 0) count = 1;

    var i: usize = 0;
    while (i < count) : (i += 1) {
        const size = @min(self.mss, data.len);
        const payload = try self.allocator.alloc(u8, size);
        errdefer self.allocator.free(payload);
        @memcpy(payload, data[0..size]);

        const seg = Segment{
            .data = payload,
            .frg = @intCast(count - i - 1),
        };
        try self.snd_queue.append(seg);
        data = data[size..];
    }
}

fn wndUnused(self: *Self) u16 {
    if (self.rcv_queue.items.len < self.rcv_wnd) {
        return @intCast(self.rcv_wnd - self.rcv_queue.items.len);
    }
    return 0;
}

pub fn flush(self: *Self) void {
    if (!self.updated) return;

    var n: usize = 0; // bytes pending in self.buffer

    var seg = Segment{
        .conv = self.conv,
        .token = self.token,
        .cmd = IKCP_CMD_ACK,
        .frg = 0,
        .wnd = self.wndUnused(),
        .una = self.rcv_nxt,
        .sn = 0,
        .ts = 0,
    };

    // flush acknowledges
    for (self.acklist.items) |ack| {
        if (n + IKCP_OVERHEAD > self.mtu) {
            self.output(self.buffer[0..n]);
            n = 0;
        }
        seg.sn = ack.sn;
        seg.ts = ack.ts;
        seg.encodeInto(self.buffer[n..]);
        n += IKCP_OVERHEAD;
    }
    self.acklist.clearRetainingCapacity();

    // probe window size if remote window is zero
    if (self.rmt_wnd == 0) {
        if (self.probe_wait == 0) {
            self.probe_wait = IKCP_PROBE_INIT;
            self.ts_probe = self.current +% self.probe_wait;
        } else if (timediff(self.current, self.ts_probe) >= 0) {
            self.probe_wait = @min(self.probe_wait + @max(self.probe_wait, IKCP_PROBE_INIT) / 2, IKCP_PROBE_LIMIT);
            self.ts_probe = self.current +% self.probe_wait;
            self.probe |= IKCP_ASK_SEND;
        }
    } else {
        self.ts_probe = 0;
        self.probe_wait = 0;
    }

    if (self.probe & IKCP_ASK_SEND != 0) {
        seg.cmd = IKCP_CMD_WASK;
        if (n + IKCP_OVERHEAD > self.mtu) {
            self.output(self.buffer[0..n]);
            n = 0;
        }
        seg.encodeInto(self.buffer[n..]);
        n += IKCP_OVERHEAD;
    }

    if (self.probe & IKCP_ASK_TELL != 0) {
        seg.cmd = IKCP_CMD_WINS;
        if (n + IKCP_OVERHEAD > self.mtu) {
            self.output(self.buffer[0..n]);
            n = 0;
        }
        seg.encodeInto(self.buffer[n..]);
        n += IKCP_OVERHEAD;
    }

    self.probe = 0;

    var cwnd = @min(self.snd_wnd, self.rmt_wnd);
    if (!self.nocwnd) cwnd = @min(self.cwnd, cwnd);

    // move segments from the send queue into the send buffer within the window
    while (timediff(self.snd_nxt, self.snd_una +% cwnd) < 0) {
        if (self.snd_queue.items.len == 0) break;

        self.snd_buf.ensureUnusedCapacity(1) catch break;
        var newseg = self.snd_queue.orderedRemove(0);
        newseg.conv = self.conv;
        newseg.token = self.token;
        newseg.cmd = IKCP_CMD_PUSH;
        newseg.wnd = seg.wnd;
        newseg.ts = self.current;
        newseg.sn = self.snd_nxt;
        self.snd_nxt += 1;
        newseg.una = self.rcv_nxt;
        newseg.resendts = self.current;
        newseg.rto = self.rx_rto;
        newseg.fastack = 0;
        newseg.xmit = 0;
        self.snd_buf.appendAssumeCapacity(newseg);
    }

    const resent: u32 = if (self.fastresend > 0) self.fastresend else 0xFFFFFFFF;
    const rtomin: u32 = if (self.nodelay == 0) self.rx_rto >> 3 else 0;

    var lost = false;
    var change = false;

    for (self.snd_buf.items) |*segment| {
        var needsend = false;

        if (segment.xmit == 0) {
            needsend = true;
            segment.xmit += 1;
            segment.rto = self.rx_rto;
            segment.resendts = self.current +% segment.rto +% rtomin;
        } else if (timediff(self.current, segment.resendts) >= 0) {
            needsend = true;
            segment.xmit += 1;
            self.xmit += 1;
            if (self.nodelay == 0) {
                segment.rto +%= @max(segment.rto, self.rx_rto);
            } else {
                const step: u32 = if (self.nodelay < 2) segment.rto else self.rx_rto;
                segment.rto +%= step / 2;
            }
            segment.resendts = self.current +% segment.rto;
            lost = true;
        } else if (segment.fastack >= resent and (segment.xmit <= self.fastlimit or self.fastlimit == 0)) {
            needsend = true;
            segment.xmit += 1;
            segment.fastack = 0;
            segment.resendts = self.current +% segment.rto;
            change = true;
        }

        if (needsend) {
            segment.ts = self.current;
            segment.wnd = seg.wnd;
            segment.una = self.rcv_nxt;

            if (n + IKCP_OVERHEAD + segment.data.len > self.mtu) {
                self.output(self.buffer[0..n]);
                n = 0;
            }

            segment.encodeInto(self.buffer[n..]);
            n += IKCP_OVERHEAD;
            @memcpy(self.buffer[n .. n + segment.data.len], segment.data);
            n += segment.data.len;

            if (segment.xmit >= self.dead_link) self.state = -1;
        }
    }

    if (n > 0) self.output(self.buffer[0..n]);

    if (change) {
        const inflight = self.snd_nxt - self.snd_una;
        self.ssthresh = @max(inflight / 2, IKCP_THRESH_MIN);
        self.cwnd = self.ssthresh + resent;
        self.incr = self.cwnd * self.mss;
    }

    if (lost) {
        self.ssthresh = @max(cwnd / 2, IKCP_THRESH_MIN);
        self.cwnd = 1;
        self.incr = self.mss;
    }

    if (self.cwnd < 1) {
        self.cwnd = 1;
        self.incr = self.mss;
    }
}

pub fn update(self: *Self, current: u32) void {
    self.current = current;

    if (!self.updated) {
        self.updated = true;
        self.ts_flush = self.current;
    }

    var slap = timediff(self.current, self.ts_flush);

    if (slap >= 10000 or slap < -10000) {
        self.ts_flush = self.current;
        slap = 0;
    }

    if (slap >= 0) {
        self.ts_flush +%= self.interval;
        if (timediff(self.ts_flush, self.current) <= 0) {
            self.ts_flush = self.current +% self.interval;
        }
        self.flush();
    }
}

/// Earliest time `update` should next be called (absolute ms).
pub fn check(self: *Self, current: u32) u32 {
    if (!self.updated) return current;

    var ts_flush = self.ts_flush;
    var tm_packet: i64 = 0x7FFFFFFF;

    if (timediff(current, self.ts_flush) >= 10000 or timediff(current, self.ts_flush) < -10000) {
        ts_flush = current;
    }

    if (timediff(current, ts_flush) >= 0) return current;

    const tm_flush = timediff(ts_flush, current);

    for (self.snd_buf.items) |s| {
        const diff = timediff(s.resendts, current);
        if (diff <= 0) return current;
        if (diff < tm_packet) tm_packet = diff;
    }

    const minimal: i64 = @min(@min(tm_flush, tm_packet), @as(i64, self.interval));
    return current + @as(u32, @intCast(minimal));
}

pub fn setMtu(self: *Self, mtu: u32) !void {
    if (mtu < 50 or mtu < IKCP_OVERHEAD) return error.InvalidMtu;
    self.buffer = try self.allocator.realloc(self.buffer, mtu);
    self.mtu = mtu;
    self.mss = mtu - @as(u32, @intCast(IKCP_OVERHEAD));
}

pub fn setNodelay(self: *Self, nodelay: u32, interval: u32, resend: u32, nc: bool) void {
    self.nodelay = nodelay;
    self.rx_minrto = if (nodelay != 0) IKCP_RTO_NDL else IKCP_RTO_MIN;
    self.interval = @min(@max(@as(u32, 10), interval), @as(u32, 5000));
    self.fastresend = resend;
    self.nocwnd = nc;
}

pub fn setWndsize(self: *Self, sndwnd: u32, rcvwnd: u32) void {
    if (sndwnd > 0) self.snd_wnd = sndwnd;
    if (rcvwnd > 0) self.rcv_wnd = @max(rcvwnd, IKCP_WND_RCV);
}
