// SDecoder 顶层接口
//   - cam0 / cam1: 请求与命中响应, 均为 valid / ready 握手
//   - sdmq_rsp: 未命中队列响应 (含 Page Walk 错误与 flushed)
//   - pw_mem_*: Page Walk 访存读地址 / 读数据通道
//   - ior: 寄存器配置接口, 读当拍返回, 写下一拍生效
interface sdecoder_if
import sdecoder_pkg::*;
import sdpwu_pkg::*;
import sdior_pkg::*;
(
    input logic clk,
    input logic rst_n
);

    timeunit      1ps;
    timeprecision 1ps;

    // CAM[0] 请求
    logic                               cam0_req_valid;
    logic                               cam0_req_ready;
    logic [REQ_ID_WIDTH-1:0]            cam0_req_id;
    logic [PA_WIDTH-1:0]                cam0_req_pa;

    // CAM[0] 响应
    logic                               cam0_rsp_ready;
    logic                               cam0_rsp_valid;
    logic [REQ_ID_WIDTH-1:0]            cam0_rsp_id;
    logic [EID_WIDTH-1:0]               cam0_rsp_eid;
    logic [HANDLE_ID_WIDTH-1:0]         cam0_rsp_handle_id;
    logic [HANDLE_VALUE_WIDTH-1:0]      cam0_rsp_handle_value;
    logic [SLA_WIDTH-1:0]               cam0_rsp_sla;

    // CAM[1] 请求
    logic                               cam1_req_valid;
    logic                               cam1_req_ready;
    logic [REQ_ID_WIDTH-1:0]            cam1_req_id;
    logic [PA_WIDTH-1:0]                cam1_req_pa;

    // CAM[1] 响应
    logic                               cam1_rsp_ready;
    logic                               cam1_rsp_valid;
    logic [REQ_ID_WIDTH-1:0]            cam1_rsp_id;
    logic [EID_WIDTH-1:0]               cam1_rsp_eid;
    logic [HANDLE_ID_WIDTH-1:0]         cam1_rsp_handle_id;
    logic [HANDLE_VALUE_WIDTH-1:0]      cam1_rsp_handle_value;
    logic [SLA_WIDTH-1:0]               cam1_rsp_sla;

    // SDMQ 响应
    logic                               sdmq_rsp_ready;
    logic                               sdmq_rsp_valid;
    logic [REQ_ID_WIDTH-1:0]            sdmq_rsp_id;
    logic [EID_WIDTH-1:0]               sdmq_rsp_eid;
    logic [HANDLE_ID_WIDTH-1:0]         sdmq_rsp_handle_id;
    logic [HANDLE_VALUE_WIDTH-1:0]      sdmq_rsp_handle_value;
    logic [SLA_WIDTH-1:0]               sdmq_rsp_sla;
    logic [SDMQ_RSP_ERR_WIDTH-1:0]      sdmq_rsp_err;
    logic                               sdmq_rsp_flushed;

    // Page Walk 访存 (读地址通道)
    logic [PW_ID_WIDTH-1:0]             pw_mem_raddr_id;
    logic [PA_WIDTH-1:0]                pw_mem_raddr;
    logic                               pw_mem_raddr_valid;
    logic                               pw_mem_raddr_ready;

    // Page Walk 访存 (读数据通道)
    logic [PW_ID_WIDTH-1:0]             pw_mem_rdata_id;
    logic [PW_RDATA_WIDTH-1:0]          pw_mem_rdata;
    logic [PW_RDATA_ERR_WIDTH-1:0]      pw_mem_rdata_err;
    logic                               pw_mem_rdata_valid;
    logic                               pw_mem_rdata_ready;

    // 寄存器配置接口 (IOR)
    logic                               ior_en;
    logic                               ior_write;
    logic [SDIOR_ADDR_WIDTH-1:0]        ior_waddr;
    logic [SDIOR_DATA_WIDTH-1:0]        ior_wdata;
    logic [SDIOR_ADDR_WIDTH-1:0]        ior_raddr;
    logic [SDIOR_DATA_WIDTH-1:0]        ior_rdata;

    // driver: 驱动 DUT 输入, 回读 ready / 响应
    clocking drv @(posedge clk);
        default input #1 output #1;

        output cam0_req_valid;
        output cam0_req_id;
        output cam0_req_pa;
        input  cam0_req_ready;
        input  cam0_rsp_valid;
        input  cam0_rsp_id;
        input  cam0_rsp_eid;
        input  cam0_rsp_handle_id;
        input  cam0_rsp_handle_value;
        input  cam0_rsp_sla;
        output cam0_rsp_ready;

        output cam1_req_valid;
        output cam1_req_id;
        output cam1_req_pa;
        input  cam1_req_ready;
        input  cam1_rsp_valid;
        input  cam1_rsp_id;
        input  cam1_rsp_eid;
        input  cam1_rsp_handle_id;
        input  cam1_rsp_handle_value;
        input  cam1_rsp_sla;
        output cam1_rsp_ready;

        input  sdmq_rsp_valid;
        input  sdmq_rsp_id;
        input  sdmq_rsp_eid;
        input  sdmq_rsp_handle_id;
        input  sdmq_rsp_handle_value;
        input  sdmq_rsp_sla;
        input  sdmq_rsp_err;
        input  sdmq_rsp_flushed;
        output sdmq_rsp_ready;

        input  pw_mem_raddr_valid;
        input  pw_mem_raddr_id;
        input  pw_mem_raddr;
        output pw_mem_raddr_ready;

        output pw_mem_rdata_id;
        output pw_mem_rdata;
        output pw_mem_rdata_err;
        output pw_mem_rdata_valid;
        input  pw_mem_rdata_ready;

        output ior_en;
        output ior_write;
        output ior_waddr;
        output ior_wdata;
        output ior_raddr;
        input  ior_rdata;
    endclocking

    // monitor: 全部采样
    clocking mon @(posedge clk);
        default input #1step;

        input cam0_req_valid;
        input cam0_req_ready;
        input cam0_req_id;
        input cam0_req_pa;
        input cam0_rsp_ready;
        input cam0_rsp_valid;
        input cam0_rsp_id;
        input cam0_rsp_eid;
        input cam0_rsp_handle_id;
        input cam0_rsp_handle_value;
        input cam0_rsp_sla;

        input cam1_req_valid;
        input cam1_req_ready;
        input cam1_req_id;
        input cam1_req_pa;
        input cam1_rsp_ready;
        input cam1_rsp_valid;
        input cam1_rsp_id;
        input cam1_rsp_eid;
        input cam1_rsp_handle_id;
        input cam1_rsp_handle_value;
        input cam1_rsp_sla;

        input sdmq_rsp_ready;
        input sdmq_rsp_valid;
        input sdmq_rsp_id;
        input sdmq_rsp_eid;
        input sdmq_rsp_handle_id;
        input sdmq_rsp_handle_value;
        input sdmq_rsp_sla;
        input sdmq_rsp_err;
        input sdmq_rsp_flushed;

        input pw_mem_raddr_id;
        input pw_mem_raddr;
        input pw_mem_raddr_valid;
        input pw_mem_raddr_ready;

        input pw_mem_rdata_id;
        input pw_mem_rdata;
        input pw_mem_rdata_err;
        input pw_mem_rdata_valid;
        input pw_mem_rdata_ready;

        input ior_en;
        input ior_write;
        input ior_waddr;
        input ior_wdata;
        input ior_raddr;
        input ior_rdata;
    endclocking

endinterface
