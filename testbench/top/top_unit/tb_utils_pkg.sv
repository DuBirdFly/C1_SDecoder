`default_nettype none

`timescale 1ns/1ps

// utils_pkg BitField 单元自检
module tb_utils_pkg;

    import utils_pkg::*;

    int unsigned checks = 0;
    int unsigned errors = 0;

    task automatic chk(input string name, input logic cond);
        checks++;
        if (!cond) begin
            errors++;
            $display("FAIL %-46s", name);
        end
        else begin
            $display("ok   %-46s", name);
        end
    endtask

    logic [31:0]  d32;
    logic [31:0]  rep32;
    logic [47:0]  d48;
    logic [47:0]  rep48;
    logic [255:0] d256;
    logic [255:0] rep256;
    logic [127:0] new_mid;

    initial begin
        d32     = 32'h1234_5678;
        rep32   = 32'h1234_5612;
        d48     = 48'h1234_5678_9abc;
        rep48   = 48'h0007_c000_0000;
        d256    = {8{32'h1234_5678}};
        rep256  = {8{32'hdead_beef}};
        new_mid = 128'h0123_4567_89ab_cdef_fedc_ba98_7654_3210;

        // 32 位
        chk("32: get_bit_field", BitField#(32)::get_bit_field(d32, 4, 8) === {24'b0, d32[11:4]});
        chk("32: set_bit_field", BitField#(32)::set_bit_field(d32, 4, 8, 8'h12) === {d32[31:12], 8'h12, d32[3:0]});
        chk("32: modify_bit_field", BitField#(32)::modify_bit_field(d32, 4, 8, rep32) === {d32[31:12], rep32[11:4], d32[3:0]});

        // 48 位
        chk("48: get_bit_field", BitField#(48)::get_bit_field(d48, 30, 5) === {43'b0, d48[34:30]});
        chk("48: set_bit_field", BitField#(48)::set_bit_field(d48, 30, 5, 5'h1f) === {d48[47:35], 5'h1f, d48[29:0]});
        chk("48: modify_bit_field", BitField#(48)::modify_bit_field(d48, 30, 5, rep48) === {d48[47:35], rep48[34:30], d48[29:0]});

        // 256 位
        chk("256: get_bit_field 高字段", BitField#(256)::get_bit_field(d256, 250, 6) === {250'b0, d256[255:250]});
        chk("256: set_bit_field 高字段", BitField#(256)::set_bit_field(d256, 250, 6, 6'h2a) === {6'h2a, d256[249:0]});
        chk("256: modify_bit_field 高字段", BitField#(256)::modify_bit_field(d256, 250, 6, rep256) === {rep256[255:250], d256[249:0]});
        chk("256: get_bit_field 中字段", BitField#(256)::get_bit_field(d256, 64, 128) === {128'b0, d256[191:64]});
        chk("256: set_bit_field 中字段", BitField#(256)::set_bit_field(d256, 64, 128, new_mid) === {d256[255:192], new_mid, d256[63:0]});
        chk("256: modify_bit_field 中字段", BitField#(256)::modify_bit_field(d256, 64, 128, rep256) === {d256[255:192], rep256[191:64], d256[63:0]});
        chk("256: get_bit_field 全宽", BitField#(256)::get_bit_field(d256, 0, 256) === d256);
        chk("256: set_bit_field 全宽", BitField#(256)::set_bit_field(d256, 0, 256, rep256) === rep256);
        chk("256: modify_bit_field 全宽", BitField#(256)::modify_bit_field(d256, 0, 256, rep256) === rep256);

        $display("\n%0d checks, %0d errors", checks, errors);
        if (errors == 0) begin
            $display("RESULT: PASS");
        end
        else begin
            $display("RESULT: FAIL");
            $fatal(1, "utils_pkg BitField 单元自检失败: %0d 条", errors);
        end
        $finish;
    end

endmodule

`default_nettype wire
