// 把探针接口绑到 sdtlb 模块上: 每个 sdtlb 实例内部会多出 u_sdtlb_if_probe_bind
// (tb_sdtlb 里路径是 dut.u_sdtlb_if_probe_bind; 以后 SDecoder 里是它自己实例化路径 + .u_sdtlb_if_probe_bind)
//
// 只做观测, 不影响 RTL.
bind sdtlb sdtlb_if_probe u_sdtlb_if_probe_bind (
    .clk                (clk),
    .rst_n              (rst_n),

    .cam0_req_valid     (cam0_req_valid),
    .cam0_req_ready     (cam0_req_ready),
    .cam0_req_item      (cam0_req_item),
    .cam0_hit_en        (cam0_hit_en),
    .cam0_hit_item      (cam0_hit_item),
    .cam0_miss_en       (cam0_miss_en),
    .cam0_miss_item     (cam0_miss_item),

    .cam1_req_valid     (cam1_req_valid),
    .cam1_req_ready     (cam1_req_ready),
    .cam1_req_item      (cam1_req_item),
    .cam1_hit_en        (cam1_hit_en),
    .cam1_hit_item      (cam1_hit_item),
    .cam1_miss_en       (cam1_miss_en),
    .cam1_miss_item     (cam1_miss_item),

    .fill_valid         (fill_valid),
    .fill_ready         (fill_ready),
    .fill_item          (fill_item),

    .inv_valid          (inv_valid),
    .inv_ready          (inv_ready),
    .inv_all            (inv_all),
    .inv_sel            (inv_sel),
    .inv_sel_pa         (inv_sel_pa)
);
