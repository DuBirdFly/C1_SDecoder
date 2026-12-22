`ifndef _UTILS_PKG_SVH_
`define _UTILS_PKG_SVH_

package utils_pkg;

    function automatic string color_msg(
        // attribute: 0: Normal, 1: Bold, 2: Dim, 3: Italic, 4: Underline, 5: Blink, 7: Reverse, 8: Hidden
        int attr,
        // foreground: 30: Black, 31: Red, 32: Green, 33: Yellow, 34: Blue, 35: Magenta, 36: Cyan, 37: White, 38/39: Default
        int fg,
        // background: 40: Black, 41: Red, 42: Green, 43: Yellow, 44: Blue, 45: Magenta, 46: Cyan, 47: White, 48/49: Default
        int bg,
        string msg
    );
        return $sformatf("\033[%0d;%0d;%0dm%s\033[0m", attr, fg, bg, msg);
    endfunction

    // 位域操作: WIDTH 为 src_data/replace_value 的位宽
    // 用法: BitField#(48)::get_bit_field(src_data, start_bit, field_width)
    class BitField #(parameter WIDTH = 32);

        static function automatic logic [WIDTH-1:0] get_bit_field (
            input logic [WIDTH-1:0] src_data,
            input int start_bit,
            input int field_width
        );
            logic [WIDTH-1:0] mask;

            if (start_bit < 0 || start_bit >= WIDTH ||
                field_width < 1 || field_width > WIDTH ||
                (start_bit + field_width) > WIDTH) begin
                $fatal(1, "[FATAL] get_bit_field: 非法参数: start_bit=%0d, field_width=%0d, WIDTH=%0d",
                       start_bit, field_width, WIDTH);
            end

            mask = ({WIDTH{1'b1}} >> (WIDTH - field_width)) << start_bit;
            return (src_data & mask) >> start_bit;

        endfunction

        static function automatic logic [WIDTH-1:0] set_bit_field (
            input logic [WIDTH-1:0] src_data,
            input int start_bit,
            input int field_width,
            input logic [WIDTH-1:0] replace_value
        );
            logic [WIDTH-1:0] mask;

            if (start_bit < 0 || start_bit >= WIDTH ||
                field_width < 1 || field_width > WIDTH ||
                (start_bit + field_width) > WIDTH) begin
                $fatal(1, "[FATAL] set_bit_field: 非法参数: start_bit=%0d, field_width=%0d, WIDTH=%0d",
                       start_bit, field_width, WIDTH);
            end

            // replace_value 超出字段宽度 (field_width) 时，多余高位会被截断，给出 warning 但不 stop
            if (field_width < WIDTH && (replace_value >> field_width) != 0) begin
                $warning(
                    "[WARN] set_bit_field: replace_value=0x%h 超出字段宽度 (field_width=%0d, start_bit=%0d), 多余高位将被截断",
                    replace_value, field_width, start_bit
                );
            end

            mask = ({WIDTH{1'b1}} >> (WIDTH - field_width)) << start_bit;
            return (src_data & ~mask) | ((replace_value << start_bit) & mask);

        endfunction

        // 用 replace_value 中 [start_bit +: field_width] 的字段替换 src_data 的同位置字段, 其余位保持不变
        static function automatic logic [WIDTH-1:0] modify_bit_field (
            input logic [WIDTH-1:0] src_data,
            input int start_bit,
            input int field_width,
            input logic [WIDTH-1:0] replace_value
        );
            logic [WIDTH-1:0] field;

            field = get_bit_field(replace_value, start_bit, field_width);
            return set_bit_field(src_data, start_bit, field_width, field);

        endfunction

    endclass

endpackage

`endif // _UTILS_PKG_SVH_
