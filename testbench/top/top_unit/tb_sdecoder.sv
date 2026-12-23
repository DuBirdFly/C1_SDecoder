`default_nettype none

`timescale 1ns/1ps

// sdecoder 顶层自检 (不使用 UVM)
//
// 场景: 先用 1 笔未命中请求触发 Page Walk 并装填 SDTLB, 之后 CAM0 连续发送
//       命中请求, 响应端在 cam0_rsp_valid 有效后等待多拍, 再断断续续地给出
//       几拍 cam0_rsp_ready.
//   1. 响应未取走时, cam0_req_ready 应被反压
//   2. 在途命中请求不丢失, 响应 FIFO 不溢出
//   3. 返回的 id / eid / handle / SLA 正确
module tb_sdecoder;

    import sdecoder_pkg::*;
    import sdpwu_pkg::*;
    import sdior_pkg::*;

    localparam CLK_PERIOD_NS = 10;
    localparam N_REQ = 30;
    localparam RSP_WAIT_CYCLES = 8;

    // 段式命中请求: PA[46:35] = 12'h002, PA[34:30] = 4
    const logic [PA_WIDTH-1:0] L1_BASE = 48'h0000_0010_0000;
    const logic [PA_WIDTH-1:0] PA_HIT  = {1'b0, 12'h002, 5'd4, 30'h0};
    const logic [PA_WIDTH-1:0] L1_ADDR = L1_BASE + 48'h20;     // L1_BASE + 12'h002 * 16

    logic clk;
    logic rst_n;

    logic                           cam0_req_valid;
    logic                           cam0_req_ready;
    logic [REQ_ID_WIDTH-1:0]        cam0_req_id;
    logic [PA_WIDTH-1:0]            cam0_req_pa;

    logic                           cam0_rsp_ready;
    logic                           cam0_rsp_valid;
    logic [REQ_ID_WIDTH-1:0]        cam0_rsp_id;
    logic [EID_WIDTH-1:0]           cam0_rsp_eid;
    logic [HANDLE_ID_WIDTH-1:0]     cam0_rsp_handle_id;
    logic [HANDLE_VALUE_WIDTH-1:0]  cam0_rsp_handle_value;
    logic [SLA_WIDTH-1:0]           cam0_rsp_sla;

    logic                           cam1_req_valid;
    logic                           cam1_req_ready;
    logic [REQ_ID_WIDTH-1:0]        cam1_req_id;
    logic [PA_WIDTH-1:0]            cam1_req_pa;

    logic                           cam1_rsp_ready;
    logic                           cam1_rsp_valid;
    logic [REQ_ID_WIDTH-1:0]        cam1_rsp_id;
    logic [EID_WIDTH-1:0]           cam1_rsp_eid;
    logic [HANDLE_ID_WIDTH-1:0]     cam1_rsp_handle_id;
    logic [HANDLE_VALUE_WIDTH-1:0]  cam1_rsp_handle_value;
    logic [SLA_WIDTH-1:0]           cam1_rsp_sla;

    logic                           sdmq_rsp_ready;
    logic                           sdmq_rsp_valid;
    logic [REQ_ID_WIDTH-1:0]        sdmq_rsp_id;
    logic [EID_WIDTH-1:0]           sdmq_rsp_eid;
    logic [HANDLE_ID_WIDTH-1:0]     sdmq_rsp_handle_id;
    logic [HANDLE_VALUE_WIDTH-1:0]  sdmq_rsp_handle_value;
    logic [SLA_WIDTH-1:0]           sdmq_rsp_sla;
    logic [SDMQ_RSP_ERR_WIDTH-1:0]  sdmq_rsp_err;
    logic                           sdmq_rsp_flushed;

    logic [PW_ID_WIDTH-1:0]         pw_mem_raddr_id;
    logic [PA_WIDTH-1:0]            pw_mem_raddr;
    logic                           pw_mem_raddr_valid;
    logic                           pw_mem_raddr_ready;

    logic [PW_ID_WIDTH-1:0]         pw_mem_rdata_id;
    logic [PW_RDATA_WIDTH-1:0]      pw_mem_rdata;
    logic [PW_RDATA_ERR_WIDTH-1:0]  pw_mem_rdata_err;
    logic                           pw_mem_rdata_valid;
    logic                           pw_mem_rdata_ready;

    logic                           ior_en;
    logic                           ior_write;
    logic [SDIOR_ADDR_WIDTH-1:0]    ior_waddr;
    logic [SDIOR_DATA_WIDTH-1:0]    ior_wdata;
    logic [SDIOR_ADDR_WIDTH-1:0]    ior_raddr;
    logic [SDIOR_DATA_WIDTH-1:0]    ior_rdata;

    // 外部存储器模型写端口
    logic                           pw_mem_wen;
    logic [PA_WIDTH-1:0]            pw_mem_waddr;
    logic [PW_RDATA_WIDTH-1:0]      pw_mem_wdata;

    int unsigned checks = 0;
    int unsigned errors = 0;

    crg_model #(
        .CLK_FREQ ( 100 )
    ) u_crg (
        .clk     (clk      ),
        .rst_n   (rst_n    )
    );

    sdpwu_mem_model #(
        .LAT_MAX ( 0 )
    ) u_mem (
        .clk                (clk                ),
        .rst_n              (rst_n              ),

        .pw_mem_wen         (pw_mem_wen         ),
        .pw_mem_waddr       (pw_mem_waddr       ),
        .pw_mem_wdata       (pw_mem_wdata       ),

        .pw_mem_raddr_valid (pw_mem_raddr_valid ),
        .pw_mem_raddr       (pw_mem_raddr       ),
        .pw_mem_raddr_id    (pw_mem_raddr_id    ),
        .pw_mem_raddr_ready (pw_mem_raddr_ready ),

        .pw_mem_rdata       (pw_mem_rdata       ),
        .pw_mem_rdata_id    (pw_mem_rdata_id    ),
        .pw_mem_rdata_valid (pw_mem_rdata_valid ),
        .pw_mem_rdata_err   (pw_mem_rdata_err   ),
        .pw_mem_rdata_ready (pw_mem_rdata_ready )
    );

    sdecoder dut (
        .clk                    (clk                            ),
        .rst_n                  (rst_n                          ),

        .cam0_req_valid         (cam0_req_valid                 ),
        .cam0_req_ready         (cam0_req_ready                 ),
        .cam0_req_id            (cam0_req_id                    ),
        .cam0_req_pa            (cam0_req_pa                    ),

        .cam0_rsp_ready         (cam0_rsp_ready                 ),
        .cam0_rsp_valid         (cam0_rsp_valid                 ),
        .cam0_rsp_id            (cam0_rsp_id                    ),
        .cam0_rsp_eid           (cam0_rsp_eid                   ),
        .cam0_rsp_handle_id     (cam0_rsp_handle_id             ),
        .cam0_rsp_handle_value  (cam0_rsp_handle_value          ),
        .cam0_rsp_sla           (cam0_rsp_sla                   ),

        .cam1_req_valid         (cam1_req_valid                 ),
        .cam1_req_ready         (cam1_req_ready                 ),
        .cam1_req_id            (cam1_req_id                    ),
        .cam1_req_pa            (cam1_req_pa                    ),

        .cam1_rsp_ready         (cam1_rsp_ready                 ),
        .cam1_rsp_valid         (cam1_rsp_valid                 ),
        .cam1_rsp_id            (cam1_rsp_id                    ),
        .cam1_rsp_eid           (cam1_rsp_eid                   ),
        .cam1_rsp_handle_id     (cam1_rsp_handle_id             ),
        .cam1_rsp_handle_value  (cam1_rsp_handle_value          ),
        .cam1_rsp_sla           (cam1_rsp_sla                   ),

        .sdmq_rsp_ready         (sdmq_rsp_ready                 ),
        .sdmq_rsp_valid         (sdmq_rsp_valid                 ),
        .sdmq_rsp_id            (sdmq_rsp_id                    ),
        .sdmq_rsp_eid           (sdmq_rsp_eid                   ),
        .sdmq_rsp_handle_id     (sdmq_rsp_handle_id             ),
        .sdmq_rsp_handle_value  (sdmq_rsp_handle_value          ),
        .sdmq_rsp_sla           (sdmq_rsp_sla                   ),
        .sdmq_rsp_err           (sdmq_rsp_err                   ),
        .sdmq_rsp_flushed       (sdmq_rsp_flushed               ),

        .pw_mem_raddr_id        (pw_mem_raddr_id                ),
        .pw_mem_raddr           (pw_mem_raddr                   ),
        .pw_mem_raddr_valid     (pw_mem_raddr_valid             ),
        .pw_mem_raddr_ready     (pw_mem_raddr_ready             ),

        .pw_mem_rdata_id        (pw_mem_rdata_id                ),
        .pw_mem_rdata           (pw_mem_rdata                   ),
        .pw_mem_rdata_err       (pw_mem_rdata_err               ),
        .pw_mem_rdata_valid     (pw_mem_rdata_valid             ),
        .pw_mem_rdata_ready     (pw_mem_rdata_ready             ),

        .ior_en                 (ior_en                         ),
        .ior_write              (ior_write                      ),
        .ior_waddr              (ior_waddr                      ),
        .ior_wdata              (ior_wdata                      ),
        .ior_raddr              (ior_raddr                      ),
        .ior_rdata              (ior_rdata                      )
    );

`ifdef DUMP_FSDB
    initial begin
        $display("===============================================");
        $display("Dumping FSDB waveforms");
        $fsdbAutoSwitchDumpfile(dump_wave_pkg::FSDB_LIMIT_SIZE, dump_wave_pkg::FSDB_FILENAME, dump_wave_pkg::FSDB_FILE_AMOUNT);
        $fsdbDumpvars(0, tb_sdecoder, "+all");
        $display("===============================================");
    end
`endif

`ifdef DUMP_SVA
    initial begin
        $display("===============================================");
        $display("Dumping FSDB SVA");
        $fsdbDumpSVA(0, tb_sdecoder);
        $display("===============================================");
    end
`endif

    // 超时保护
    initial begin
        #(CLK_PERIOD_NS * 5000);
        $fatal(1, "tb_sdecoder 超时");
    end

    task automatic chk(input string name, input logic cond);
        checks++;
        if (cond !== 1'b1) begin
            errors++;
            $display("FAIL %-46s", name);
        end
        else begin
            $display("ok   %-46s", name);
        end
    endtask

    // 布置外部存储器 (16B 对齐)
    task automatic mem_write(
        input logic [PA_WIDTH-1:0]      addr,
        input logic [PW_RDATA_WIDTH-1:0] data
    );
        @(negedge clk);
        pw_mem_wen   = 1'b1;
        pw_mem_waddr = addr;
        pw_mem_wdata = data;
        @(negedge clk);
        pw_mem_wen   = 1'b0;
    endtask

    task automatic do_ior_write(
        input logic [SDIOR_ADDR_WIDTH-1:0] addr,
        input logic [SDIOR_DATA_WIDTH-1:0] data
    );
        @(negedge clk);
        ior_en    = 1'b1;
        ior_write = 1'b1;
        ior_waddr = addr;
        ior_wdata = data;
        @(negedge clk);
        ior_en    = 1'b0;
        ior_write = 1'b0;
        ior_waddr = '0;
        ior_wdata = '0;
    endtask

    // 发一笔 CAM0 请求, 等握手后撤销 valid
    task automatic cam0_req_once(
        input logic [REQ_ID_WIDTH-1:0] id,
        input logic [PA_WIDTH-1:0]     pa
    );
        @(negedge clk);
        cam0_req_valid = 1'b1;
        cam0_req_id    = id;
        cam0_req_pa    = pa;
        do @(posedge clk); while (cam0_req_ready !== 1'b1);
        @(negedge clk);
        cam0_req_valid = 1'b0;
        cam0_req_id    = '0;
        cam0_req_pa    = '0;
    endtask

    // 等一笔 Page Walk 结果装填 SDTLB, 且 SDTLB 装填流水结束
    task automatic wait_fill_done();
        int unsigned cnt;
        cnt = 0;
        while (1) begin
            @(posedge clk);
            if ((dut.fill_valid === 1'b1) && (dut.fill_ready === 1'b1)) begin
                break;
            end
            cnt++;
            if (cnt > 500) begin
                $fatal(1, "等待 SDTLB 装填超时");
            end
        end

        // 等 SDTLB 装填流水结束, 期间不能做 CAM 查表
        cnt = 0;
        do begin
            @(posedge clk);
            cnt++;
            if (cnt > 50) begin
                $fatal(1, "等待 SDTLB 装填流水结束超时");
            end
        end while (dut.u_sdtlb.fill_busy !== 1'b0);
    endtask

    function automatic logic [SLA_WIDTH-1:0] calc_sla(
        input logic [PA_WIDTH-1:0]          pa,
        input logic [PA_BASE_WIDTH-1:0]     pa_base,
        input logic [S_PFN_WIDTH-1:0]       s_pfn
    );
        logic [S_PFN_WIDTH-1:0] sla_base;
        sla_base = s_pfn + pa[PA_BASE_LSB +: PA_UP_WIDTH] - pa_base[PA_UP_WIDTH-1:0];
        return {sla_base, pa[PA_BASE_LSB-1:0]};
    endfunction

    initial begin
        SDPWU_PTE_L1_t                  l1_pte;
        logic [PA_BASE_WIDTH-1:0]       exp_pa_base;
        logic [SLA_WIDTH-1:0]           exp_sla;
        logic [REQ_ID_WIDTH-1:0]        req_id_next;
        logic [REQ_ID_WIDTH-1:0]        rsp_id_exp;
        int unsigned                    accepted;
        int unsigned                    received;
        int unsigned                    wait_cnt;
        int unsigned                    cycle_cnt;
        int unsigned                    stall_cycles;
        int unsigned                    stall_blocked;
        logic                           req_hs;
        logic                           rsp_hs;

        cam0_req_valid = 1'b0;
        cam0_req_id    = '0;
        cam0_req_pa    = '0;
        cam0_rsp_ready = 1'b0;

        cam1_req_valid = 1'b0;
        cam1_req_id    = '0;
        cam1_req_pa    = '0;
        cam1_rsp_ready = 1'b0;

        sdmq_rsp_ready = 1'b0;

        ior_en         = 1'b0;
        ior_write      = 1'b0;
        ior_waddr      = '0;
        ior_wdata      = '0;
        ior_raddr      = '0;

        pw_mem_wen     = 1'b0;
        pw_mem_waddr   = '0;
        pw_mem_wdata   = '0;

        wait (rst_n === 1'b1);
        repeat (4) @(posedge clk);

        // ====================================================================
        // 布置一级页表: 段式命中, 覆盖 PA_HIT
        // ====================================================================
        l1_pte = '0;
        l1_pte.eid          = 11'h123;
        l1_pte.handle_id    = 11'h456;
        l1_pte.handle_value = 10'h2aa;
        l1_pte.s_pfn        = 23'h12345;
        l1_pte.seg_base     = 5'd3;
        l1_pte.seg_len      = 5'd2;
        l1_pte.type_bit     = 1'b1;
        l1_pte.valid        = 1'b1;

        mem_write(L1_ADDR, {{(PW_RDATA_WIDTH-PTE_L1_BIT_WIDTH){1'b0}}, l1_pte});
        do_ior_write(ADDR_SDECODER_PTBR,
                     {{(SDIOR_DATA_WIDTH-PA_WIDTH){1'b0}}, L1_BASE});

        exp_pa_base = {PA_HIT[PA_WIDTH-1:PA_HIGH_LSB], l1_pte.seg_base};
        exp_sla     = calc_sla(PA_HIT, exp_pa_base, l1_pte.s_pfn);

        // ====================================================================
        // 先用 1 笔未命中请求触发 Page Walk, 把条目装填进 SDTLB
        // ====================================================================
        cam0_req_once(REQ_ID_WIDTH'(0), PA_HIT);
        wait_fill_done();

        // ====================================================================
        // 连续发命中请求; 响应端等 cam0_rsp_valid 很多拍后, 断断续续给 ready
        // ====================================================================
        req_id_next = REQ_ID_WIDTH'(1);
        rsp_id_exp  = REQ_ID_WIDTH'(1);
        accepted    = 0;
        received    = 0;
        wait_cnt    = 0;
        cycle_cnt   = 0;
        stall_cycles  = 0;
        stall_blocked = 0;

        @(negedge clk);
        cam0_req_valid = 1'b1;
        cam0_req_id    = req_id_next;
        cam0_req_pa    = PA_HIT;
        cam0_rsp_ready = 1'b0;

        while (received < N_REQ) begin
            @(posedge clk);
            cycle_cnt++;
            if (cycle_cnt > 3000) begin
                $fatal(1, "tb_sdecoder 等待响应超时");
            end

            req_hs = (cam0_req_valid === 1'b1) && (cam0_req_ready === 1'b1);
            rsp_hs = (cam0_rsp_valid === 1'b1) && (cam0_rsp_ready === 1'b1);

            if ((cam0_rsp_valid === 1'b1) && (cam0_rsp_ready === 1'b0)) begin
                stall_cycles++;
                if (cam0_req_ready === 1'b0) begin
                    stall_blocked++;
                end
            end

            if (req_hs) begin
                accepted++;
            end

            if (rsp_hs) begin
                chk($sformatf("响应 %0d: id/eid/handle/SLA 正确", received),
                    (cam0_rsp_id === rsp_id_exp) &&
                    (cam0_rsp_eid === l1_pte.eid) &&
                    (cam0_rsp_handle_id === l1_pte.handle_id) &&
                    (cam0_rsp_handle_value === l1_pte.handle_value) &&
                    (cam0_rsp_sla === exp_sla));
                received++;
                rsp_id_exp = (rsp_id_exp == REQ_ID_WIDTH'(15)) ?
                             REQ_ID_WIDTH'(1) : (rsp_id_exp + 1'b1);
            end

            @(negedge clk);

            if (req_hs) begin
                if (accepted == N_REQ) begin
                    cam0_req_valid = 1'b0;
                end
                else begin
                    req_id_next = (req_id_next == REQ_ID_WIDTH'(15)) ?
                                  REQ_ID_WIDTH'(1) : (req_id_next + 1'b1);
                    cam0_req_valid = 1'b1;
                    cam0_req_id    = req_id_next;
                    cam0_req_pa    = PA_HIT;
                end
            end

            if (rsp_hs) begin
                cam0_rsp_ready = 1'b0;
                wait_cnt       = 0;
            end
            else if ((cam0_rsp_valid === 1'b1) && (cam0_rsp_ready === 1'b0)) begin
                wait_cnt++;
                if (wait_cnt >= RSP_WAIT_CYCLES) begin
                    cam0_rsp_ready = 1'b1;
                    wait_cnt       = 0;
                end
            end
            else if (cam0_rsp_valid !== 1'b1) begin
                cam0_rsp_ready = 1'b0;
                wait_cnt       = 0;
            end
        end

        @(posedge clk);
        @(negedge clk);
        chk("所有请求均被接收",                  accepted == N_REQ);
        chk("所有请求均返回",                    received == N_REQ);
        chk("经历多拍响应反压",                  stall_cycles > RSP_WAIT_CYCLES);
        chk("响应未取走时请求一直被反压",        stall_blocked == stall_cycles);
        chk("全部返回后 cam0_rsp_valid = 0",     cam0_rsp_valid === 1'b0);

        $display("\n%0d checks, %0d errors", checks, errors);
        if (errors == 0) begin
            $display("RESULT: PASS");
        end
        else begin
            $display("RESULT: FAIL");
            $fatal(1, "sdecoder 顶层自检失败: %0d 条", errors);
        end
        $finish;
    end

endmodule

`default_nettype wire
