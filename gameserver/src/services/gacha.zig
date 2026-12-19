const std = @import("std");
const protocol = @import("protocol");
const Session = @import("../Session.zig");
const Packet = @import("../Packet.zig");
const Data = @import("../data.zig");
const Logic = @import("../utils/logic.zig");

const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;
const CmdID = protocol.CmdID;

pub fn onGetGachaInfo(session: *Session, _: *const Packet, allocator: Allocator) !void {
    var rsp = try protocol.client.gacha_info.standardBanner(allocator, Logic.Banner().GetStandardBanner());
    defer rsp.deinit();
    try session.send(CmdID.CmdGetGachaInfoScRsp, rsp);
}
pub fn onBuyGoods(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    // The protobuf dependency does not free partial messages on decode failure.
    var request_arena = std.heap.ArenaAllocator.init(allocator);
    defer request_arena.deinit();
    const req = try packet.getProto(protocol.client.BuyGoodsCsReq, request_arena.allocator());
    defer req.deinit();
    var rsp = protocol.client.BuyGoodsScRsp.init(allocator);
    defer rsp.deinit();
    rsp.shop_id = req.shop_id;
    rsp.goods_id = req.goods_id;
    rsp.goods_buy_times = req.goods_num;
    rsp.return_item_list = protocol.client.ItemList.init(allocator);
    try rsp.return_item_list.?.item_list.append(.{ .item_id = 101, .num = 100 });
    try session.send(CmdID.CmdBuyGoodsScRsp, rsp);
}

pub fn onExchangeHcoin(session: *Session, packet: *const Packet, allocator: Allocator) !void {
    const req = try packet.getProto(protocol.client.business_actions.ExchangeHcoinCsReq, allocator);
    defer req.deinit();

    var rsp = protocol.client.business_actions.ExchangeHcoinScRsp.init(allocator);
    rsp.num = req.num;
    rsp.retcode = 0;

    try session.send(CmdID.CmdExchangeHcoinScRsp, rsp);
}

var five_star_pity: u32 = 0;
var four_star_pity: u32 = 0;
var guaranteed_five_star_rate_up: bool = false;
var guaranteed_four_star_rate_up: bool = false;
fn pow(base: f64, exp: f64) f64 {
    return @exp(exp * @log(base));
}
fn getFiveStarRate(gacha_count: u32) f64 {
    if (gacha_count < 21) {
        return 0.02;
    }
    if (gacha_count < 72) {
        return 0.008;
    }
    const excess_pulls = @as(f64, @floatFromInt(gacha_count - 71));
    return 0.008 + (1.0 - 0.008) * pow(excess_pulls / 18.0, 2.8);
}
fn getFourStarRate(gacha_count: u32) f64 {
    if (gacha_count < 6) {
        return 0.055;
    }
    const excess_pulls = @as(f64, @floatFromInt(gacha_count - 5));
    return 0.055 + (1.0 - 0.055) * pow(excess_pulls / 3.5, 2.2);
}
fn pickRandomId(banner: []const u32) u32 {
    const idx = std.crypto.random.intRangeLessThan(usize, 0, banner.len);
    return banner[idx];
}

pub fn onDoGacha(session: *Session, packet: *const Packet, allocator: std.mem.Allocator) !void {
    const req = try packet.getProto(protocol.client.DoGachaCsReq, allocator);
    defer req.deinit();

    var response = blk: {
        const source_allocator = allocator;
        var rsp = protocol.DoGachaScRsp.init(source_allocator);
        errdefer rsp.deinit();
        const rnd = std.crypto.random;

        var selected_ids = std.ArrayList(u32).init(source_allocator);
        defer selected_ids.deinit();
        var got_four_or_better = false;
        for (0..req.gacha_num) |_| {
            const five_star_rate = getFiveStarRate(five_star_pity);
            const four_star_rate = getFourStarRate(four_star_pity);
            const random_value = rnd.float(f64);
            var selected_banner: []const u32 = &Data.LightconeList_3;
            if (random_value < five_star_rate or five_star_pity == 89) {
                got_four_or_better = true;
                five_star_pity = 0;
                if (guaranteed_five_star_rate_up) {
                    selected_banner = Logic.Banner().GetRateUp();
                    guaranteed_five_star_rate_up = false;
                } else {
                    if (rnd.boolean()) {
                        selected_banner = Logic.Banner().GetRateUp();
                    } else {
                        selected_banner = Logic.Banner().GetStandardBanner();
                        guaranteed_five_star_rate_up = true;
                    }
                }
            } else if (four_star_pity == 9 or random_value < (five_star_rate + four_star_rate)) {
                four_star_pity = 0;
                got_four_or_better = true;

                if (guaranteed_four_star_rate_up or rnd.float(f64) < 0.70) {
                    selected_banner = Logic.Banner().GetRateUpFourStar();
                    guaranteed_four_star_rate_up = false;
                } else {
                    if (rnd.boolean()) {
                        selected_banner = Data.AvatarList;
                    } else {
                        selected_banner = &Data.LightconeList_4;
                    }
                    guaranteed_four_star_rate_up = true;
                }
            } else {
                four_star_pity += 1;
            }
            five_star_pity += 1;
            try selected_ids.append(pickRandomId(selected_banner));
        }
        if (req.gacha_num > 1 and !got_four_or_better) {
            selected_ids.items[
                std.crypto.random.intRangeLessThan(usize, 0, selected_ids.items.len)
            ] = pickRandomId(Logic.Banner().GetRateUpFourStar());
        }
        for (selected_ids.items) |id| {
            var gacha_item = protocol.GachaItem.init(source_allocator);
            errdefer gacha_item.deinit();
            gacha_item.transfer_item_list = protocol.ItemList.init(source_allocator);
            gacha_item.token_item = protocol.ItemList.init(source_allocator);
            gacha_item.gacha_item = .{ .item_id = id };
            gacha_item.is_new = false;
            const back_item = &gacha_item.token_item.?.item_list;
            const transfer_item = &gacha_item.transfer_item_list.?.item_list;
            if (id < 10000) {
                if (Logic.inlist(id, Logic.Banner().GetRateUp()) or Logic.inlist(id, Logic.Banner().GetStandardBanner())) {
                    try transfer_item.appendSlice(&[_]protocol.Item{
                        .{ .item_id = id + 10000, .num = 1 },
                        .{ .item_id = 252, .num = 20 },
                    });
                } else {
                    try transfer_item.append(.{ .item_id = 252, .num = 20 });
                }
            }
            try back_item.append(.{ .item_id = 252, .num = 20 });
            try rsp.gacha_item_list.append(gacha_item);
        }
        rsp.gacha_num = req.gacha_num;
        rsp.gacha_id = req.gacha_id;
        rsp.ceiling_num = 200;
        rsp.retcode = 0;

        std.log.scoped(.gacha).debug("draw completed: banner={d} count={d} pity5={d} pity4={d}", .{ req.gacha_id, req.gacha_num, five_star_pity, four_star_pity });

        break :blk rsp;
    };
    defer response.deinit();
    try session.send(protocol.CmdID.CmdDoGachaScRsp, response);
}
