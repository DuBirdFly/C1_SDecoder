`default_nettype none
`timescale 1ns/1ps

// sdpwu_top 单元自检 (不使用 UVM): 两个请求并发, 检查 start / finish 轮转仲裁、
// 访存读地址 id 轮转以及读数据按 id 路由.
module tb_sdpwu_top;

    import sdecoder_pkg::*;
    import sdpwu_pkg::*;

    localparam CLK_PERIOD_NS = 10;
    const logic [PA_WIDTH-1:0] L1_BASE = 48'h0000_0010_0000;
    const logic [PA_WIDTH-1:0] L2_BASE = 48'h0000_0002_0000;
    const logic [PA_WIDTH-1:0] PA1     = 48'h0000_8000_0000; // PA[34:30] = 2
    const logic [PA_WIDTH-1:0] PA2     = 48'h0010_0000_0000; // PA[46:35] = 2, PA[34:30] = 0

    logic clk;
    logic rst_n;

    logic [PA_WIDTH-1:0]                    sdt_l1_base = L1_BASE;
    logic [PW_ID_WIDTH-1:0]                 pw_mem_raddr_id;
    logic [PA_WIDTH-1:0]                    pw_mem_raddr;
    logic                                   pw_mem_raddr_valid;
    logic                                   pw_mem_raddr_ready;
    logic [PW_ID_WIDTH-1:0]                 pw_mem_rdata_id;
    logic [PW_RDATA_WIDTH-1:0]              pw_mem_rdata;
    logic [PW_RDATA_ERR_WIDTH-1:0]          pw_mem_rdata_err;
    logic                                   pw_mem_rdata_valid;
    logic                                   pw_mem_rdata_ready;
    logic                                   pw_start_valid;
    logic                                   pw_start_ready = 0;
    SDPWU_START_t                           pw_start_item = '0;
    logic                                   pw_finish_ready = 0;
    logic                                   pw_finish_valid;
    SDPWU_FINISH_t                          pw_finish_item;

    crg_model #(
        .CLK_FREQ ( 100 )
    ) u_crg (
        .clk     (clk      ),
        .rst_n   (rst_n    )
    );

    sdpwu_top dut (
        .clk                (clk                ),
        .rst_n              (rst_n              ),
        .sdt_l1_base        (sdt_l1_base        ),
        .pw_mem_raddr_id    (pw_mem_raddr_id    ),
        .pw_mem_raddr       (pw_mem_raddr       ),
        .pw_mem_raddr_valid (pw_mem_raddr_valid ),
        .pw_mem_raddr_ready (pw_mem_raddr_ready ),
        .pw_mem_rdata_id    (pw_mem_rdata_id    ),
        .pw_mem_rdata       (pw_mem_rdata       ),
        .pw_mem_rdata_err   (pw_mem_rdata_err   ),
        .pw_mem_rdata_valid (pw_mem_rdata_valid ),
        .pw_mem_rdata_ready (pw_mem_rdata_ready ),
        .pw_start_valid     (pw_start_valid     ),
        .pw_start_ready     (pw_start_ready     ),
        .pw_start_item      (pw_start_item      ),
        .pw_finish_ready    (pw_finish_ready    ),
        .pw_finish_valid    (pw_finish_valid    ),
        .pw_finish_item     (pw_finish_item     )
    );

    // ---------------------------------------------------------------------
    // 页表内容
    // ---------------------------------------------------------------------
    SDPWU_PTE_L1_t pte_l1_pa1;
    SDPWU_PTE_L1_t pte_l1_pa2;
    SDPWU_PTE_L2_t pte_l2_pa2;
    logic [PW_RDATA_WIDTH-1:0] l1_word_pa1;
    logic [PW_RDATA_WIDTH-1:0] l1_word_pa2;
    logic [PW_RDATA_WIDTH-1:0] l2_word_pa2;

    always_comb begin
        pte_l1_pa1 = '0;
        pte_l1_pa1.valid        = 1'b1;
        pte_l1_pa1.type_bit     = 1'b1;
        pte_l1_pa1.seg_base     = 5'd2;
        pte_l1_pa1.seg_len      = 5'd3;
        pte_l1_pa1.s_pfn        = 23'h12345;
        pte_l1_pa1.eid          = 11'h111;
        pte_l1_pa1.handle_id    = 11'h222;
        pte_l1_pa1.handle_value = 10'h155;

        pte_l1_pa2 = '0;
        pte_l1_pa2.valid        = 1'b1;
        pte_l1_pa2.type_bit     = 1'b0;
        pte_l1_pa2.l2_base      = L2_BASE[PA_WIDTH-1:PTE_L2_BYTE_LSB];
        pte_l1_pa2.s_pfn        = 23'h1ABCD;
        pte_l1_pa2.eid          = 11'h0AA;
        pte_l1_pa2.handle_id    = 11'h0BB;
        pte_l1_pa2.handle_value = 10'h1CC;

        pte_l2_pa2 = '0;
        pte_l2_pa2.valid        = 1'b1;
        pte_l2_pa2.s_pfn        = 23'h23456;
        pte_l2_pa2.eid          = 11'h333;
        pte_l2_pa2.handle_id    = 11'h444;
        pte_l2_pa2.handle_value = 10'h2AA;

        l1_word_pa1 = '0;
        l1_word_pa1[PTE_L1_BIT_WIDTH-1:0] = pte_l1_pa1;

        l1_word_pa2 = '0;
        l1_word_pa2[PTE_L1_BIT_WIDTH-1:0] = pte_l1_pa2;

        l2_word_pa2 = '0;
        l2_word_pa2[PTE_L2_BIT_WIDTH-1:0] = pte_l2_pa2;
    end

    function automatic logic [PW_RDATA_WIDTH-1:0] mem_read(input logic [PA_WIDTH-1:0] addr);
        logic [PA_WIDTH-1:0] key;
        key = addr & ~48'hf;
        if (key == L1_BASE) begin
            return l1_word_pa1;
        end
        else if (key == (L1_BASE + 48'd32)) begin
            return l1_word_pa2;
        end
        else if (key == L2_BASE) begin
            return l2_word_pa2;
        end
        else begin
            return '0;
        end
    endfunction

    // ---------------------------------------------------------------------
    // 存储器模型: 一次处理一个读请求, 地址通道等待 3 拍后握手
    // ---------------------------------------------------------------------
    typedef enum logic [1:0] {
        M_IDLE,
        M_WAIT,
        M_ACK,
        M_DATA
    } mem_state_e;

    mem_state_e                 mem_state;
    logic [1:0]                 mem_wait_cnt;
    logic [PA_WIDTH-1:0]        mem_addr_q;
    logic [PW_ID_WIDTH-1:0]     mem_id_q;
    logic [PW_RDATA_WIDTH-1:0]  mem_rdata_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_state          <= M_IDLE;
            mem_wait_cnt       <= '0;
            mem_addr_q         <= '0;
            mem_id_q           <= '0;
            mem_rdata_q        <= '0;
            pw_mem_raddr_ready <= 1'b0;
            pw_mem_rdata_valid <= 1'b0;
            pw_mem_rdata       <= '0;
            pw_mem_rdata_id    <= '0;
            pw_mem_rdata_err   <= '0;
        end
        else begin
            case (mem_state)
                M_IDLE: begin
                    pw_mem_raddr_ready <= 1'b0;
                    pw_mem_rdata_valid <= 1'b0;
                    if (pw_mem_raddr_valid) begin
                        mem_addr_q   <= pw_mem_raddr;
                        mem_id_q     <= pw_mem_raddr_id;
                        mem_wait_cnt <= 2'd3;
                        mem_state    <= M_WAIT;
                    end
                end
                M_WAIT: begin
                    if (mem_wait_cnt == '0) begin
                        pw_mem_raddr_ready <= 1'b1;
                        mem_rdata_q        <= mem_read(mem_addr_q);
                        mem_state          <= M_ACK;
                    end
                    else begin
                        mem_wait_cnt <= mem_wait_cnt - 1'b1;
                    end
                end
                M_ACK: begin
                    pw_mem_raddr_ready <= 1'b0;
                    pw_mem_rdata       <= mem_rdata_q;
                    pw_mem_rdata_id    <= mem_id_q;
                    pw_mem_rdata_err   <= '0;
                    pw_mem_rdata_valid <= 1'b1;
                    mem_state          <= M_DATA;
                end
                M_DATA: begin
                    if (pw_mem_rdata_ready) begin
                        pw_mem_rdata_valid <= 1'b0;
                        mem_state          <= M_IDLE;
                    end
                end
                default: begin
                    mem_state <= M_IDLE;
                end
            endcase
        end
    end

    // ---------------------------------------------------------------------
    // 记录访存读地址握手, 便于检查 id
    // ---------------------------------------------------------------------
    int unsigned raddr_cnt = 0;
    logic [PW_ID_WIDTH-1:0] raddr_id_log [0:7];
    logic [PA_WIDTH-1:0]    raddr_addr_log [0:7];

    always @(posedge clk) begin
        if (rst_n && pw_mem_raddr_valid && pw_mem_raddr_ready) begin
            raddr_id_log[raddr_cnt]   = pw_mem_raddr_id;
            raddr_addr_log[raddr_cnt] = pw_mem_raddr;
            raddr_cnt                 = raddr_cnt + 1;
        end
    end

    // ---------------------------------------------------------------------
    // 检查
    // ---------------------------------------------------------------------
    int unsigned err_cnt = 0;

    task automatic check(input bit cond, input string msg);
        if (!cond) begin
            err_cnt = err_cnt + 1;
            $display("FAIL %s", msg);
        end
        else begin
            $display("PASS %s", msg);
        end
    endtask

    task automatic issue_start(
        input logic [PA_WIDTH-1:0]       pa,
        input logic [SDMQ_DEPTH-1:0]     start_vec
    );
        @(negedge clk);
        pw_start_item.pa                = pa;
        pw_start_item.sdmq_start_vector = start_vec;
        pw_start_ready                  = 1'b1;
        while (pw_start_valid !== 1'b1) begin
            @(negedge clk);
        end
        @(posedge clk);
        @(negedge clk);
        pw_start_ready = 1'b0;
        pw_start_item  = '0;
    endtask

    task automatic wait_finish(
        output SDPWU_FINISH_t got,
        input  int unsigned   stall_cycles
    );
        @(negedge clk);
        while (pw_finish_valid !== 1'b1) begin
            @(negedge clk);
        end
        got = pw_finish_item;
        for (int unsigned i = 0; i < stall_cycles; i++) begin
            @(negedge clk);
            check(pw_finish_valid === 1'b1, "finish valid hold");
            check(pw_finish_item === got,   "finish item stable");
        end
        pw_finish_ready = 1'b1;
        @(posedge clk);
        @(negedge clk);
        pw_finish_ready = 1'b0;
    endtask

    initial begin
        SDPWU_FINISH_t got;
        SDPWU_FINISH_t exp;
        logic [SDMQ_DEPTH-1:0] vec1;
        logic [SDMQ_DEPTH-1:0] vec2;

        vec1 = '0;
        vec1[0] = 1'b1;
        vec2 = '0;
        vec2[1] = 1'b1;

        wait (rst_n === 1'b1);
        repeat (2) @(negedge clk);

        check(pw_start_valid === 1'b1, "all sdpwu idle");
        check(pw_finish_valid === 1'b0, "no finish at start");

        // 连续发起两个请求: 分别命中段式 (PA1) 和页式 (PA2)
        issue_start(PA1, vec1);
        issue_start(PA2, vec2);

        // 等待并检查第一个 finish, 期间拉低 ready 检查荷载稳定
        wait_finish(got, 3);
        exp = '0;
        exp.tag_item.pa_base     = {PA1[PA_WIDTH-1:PA_HIGH_LSB], pte_l1_pa1.seg_base};
        exp.tag_item.pa_up       = pte_l1_pa1.seg_base + pte_l1_pa1.seg_len;
        exp.data_item.eid        = pte_l1_pa1.eid;
        exp.data_item.handle_id  = pte_l1_pa1.handle_id;
        exp.data_item.handle_value = pte_l1_pa1.handle_value;
        exp.data_item.s_pfn      = pte_l1_pa1.s_pfn;
        exp.err                  = '0;
        exp.sdpwu_start_item.pa                = PA1;
        exp.sdpwu_start_item.sdmq_start_vector = vec1;
        check(got === exp, "first finish (PA1 segment hit)");

        wait_finish(got, 1);
        exp = '0;
        exp.tag_item.pa_base     = PA2[PA_WIDTH-1:PA_BASE_LSB];
        exp.tag_item.pa_up       = PA2[PA_BASE_LSB +: PA_UP_WIDTH];
        exp.data_item.eid        = pte_l2_pa2.eid;
        exp.data_item.handle_id  = pte_l2_pa2.handle_id;
        exp.data_item.handle_value = pte_l2_pa2.handle_value;
        exp.data_item.s_pfn      = pte_l2_pa2.s_pfn;
        exp.err                  = '0;
        exp.sdpwu_start_item.pa                = PA2;
        exp.sdpwu_start_item.sdmq_start_vector = vec2;
        check(got === exp, "second finish (PA2 page hit)");

        // 访存读地址 id: 两次 L1 读 + 一次 L2 读
        check(raddr_cnt == 3, "three memory reads");
        check(raddr_id_log[0] == PW_ID_WIDTH'(0), "first read id 0");
        check(raddr_id_log[1] == PW_ID_WIDTH'(1), "second read id 1");
        check(raddr_id_log[2] == PW_ID_WIDTH'(1), "third read id 1 (L2)");

        repeat (5) @(posedge clk);
        check(pw_start_valid === 1'b1, "all sdpwu idle after walks");
        check(pw_finish_valid === 1'b0, "no finish after walks");

        repeat (2) @(posedge clk);      // 排空断言

        if (err_cnt == 0) begin
            $display("RESULT: PASS");
        end
        else begin
            $display("RESULT: FAIL err_cnt=%0d", err_cnt);
        end
        $finish;
    end

    // 超时保护
    initial begin
        #(CLK_PERIOD_NS * 2000);
        $fatal(1, "tb_sdpwu_top 超时");
    end

endmodule

`default_nettype wire
