// 把探针接口绑到 sdtlb 模块上: 每个 sdtlb 实例内部会多出 u_sdtlb_if_probe_bind
// (tb_sdtlb 里路径是 dut.u_sdtlb.u_sdtlb_if_probe_bind; 以后 SDecoder 里是它自己实例化路径 + .u_sdtlb_if_probe_bind)
//
// 只做观测, 不影响 RTL.
bind sdtlb sdtlb_if_probe u_sdtlb_if_probe_bind (
    .clk                (clk),
    .rst_n              (rst_n),

    .cam0_req_en        (cam0_req_valid),   // 探针端口还叫 req_en, 接 RTL 的 req_valid
    .cam0_req_pa        (cam0_req_item.pa),
    .cam0_hit           (cam0_hit_en),
    .cam0_hit_tag_item  (cam0_hit_item.tag_item),
    .cam0_hit_data_item (cam0_hit_item.data_item),

    .cam1_req_en        (cam1_req_valid),   // 探针端口还叫 req_en, 接 RTL 的 req_valid
    .cam1_req_pa        (cam1_req_item.pa),
    .cam1_hit           (cam1_hit_en),
    .cam1_hit_tag_item  (cam1_hit_item.tag_item),
    .cam1_hit_data_item (cam1_hit_item.data_item),

    .fill_en            (fill_valid),    // 探针端口还叫 fill_en, 接 RTL 的 fill_valid
    .fill_pa_base       (fill_item.tag_item.pa_base),
    .fill_pa_up         (fill_item.tag_item.pa_up),
    .fill_eid           (fill_item.data_item.eid),
    .fill_token_id      (fill_item.data_item.token_id),
    .fill_token_value   (fill_item.data_item.token_value),
    .fill_s_pfn         (fill_item.data_item.s_pfn),

    .inv_en             (inv_valid),     // 探针端口还叫 inv_en, 接 RTL 的 inv_valid
    .inv_all            (inv_all),
    .inv_sel            (inv_sel),
    .inv_sel_pa         (inv_sel_pa)
);
