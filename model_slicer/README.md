# Model Slicer Tool

> **Đã được thay thế bởi [`logic_trace/`](../logic_trace/README.md)** cho workflow
> requirement-trace: bản đó không cần Simulink Check, và có luật collapse
> (dừng tại outport cùng cấp đã mang tín hiệu). Giữ tool này cho trường hợp cần
> trace up/down quanh một block bất kỳ ở giữa model.

Tool trace dependency của block trong Simulink model (upstream / downstream / bothstream),
highlight trực tiếp trên model, và export thông tin port của slice cho tool
requirement-tracing phía sau (đọc ARXML).

## Yêu cầu

- MATLAB R2021a trở lên
- Simulink
- **Simulink Check** (cung cấp `slslicer` — Model Slicer engine)

## Cách dùng (GUI)

```matlab
addpath('model_slicer');   % chạy từ thư mục gốc repo
slicer_gui
```

1. Mở model Simulink, click chọn block cần trace.
2. Bấm **Trace Up** / **Trace Down** / **Trace Both** — tool tự lấy block đang
   chọn trong Simulink editor và highlight toàn bộ logic liên quan ngay trên
   model (model chuyển sang slicer mode: phần không liên quan bị mờ đi).
   Không có block nào được chọn thì tool dùng đường dẫn gõ trong ô text
   (ví dụ `mymodel/Controller/Sum1`); nút **Use model selection** đồng bộ ô
   text với selection hiện tại.
3. **Clear** — xóa highlight, trả model về trạng thái bình thường.
4. **Export Ports (JSON + CSV)** — xuất thông tin port/block của slice hiện tại.
5. **Highlight color** — đổi màu slice (Red / Green / Blue). Slice mode tự
   làm mờ các block ngoài slice sẵn; dropdown này chỉ đổi màu của block
   trong slice cho nổi hơn. Đổi khi đang có trace thì re-color ngay.

> Model AUTOSAR dùng In/Out Bus Element: tên block auto (`InBusElement1`…)
> khó đọc, nên log của GUI hiện `PortName.Element` (ví dụ `InBus.sensor.temp`)
> kèm path thật trong ngoặc. Export JSON/CSV vẫn giữ nguyên format cũ.

## Cách dùng (headless — không GUI)

Dùng cho workflow tự động (bước 4 trong CLAUDE.md):

```matlab
core = SlicerCore();
core.HighlightColor = 'R';                            % 'R' | 'G' | 'B' (default 'R')
core.trace('mymodel/Controller/Sum1', 'upstream');   % hoặc 'downstream' | 'bidirectional'
[info, jsonFile, csvFile] = core.exportPorts('slice_export');
core.clearTrace();
delete(core);
```

## Format export (contract cho tool 2)

`<model>_slice_ports.json`:

```json
{
  "model": "mymodel",
  "startBlock": "mymodel/Controller/Sum1",
  "direction": "upstream",
  "generatedOn": "2026-07-20 21:00:00",
  "rootInports":  [{ "name": "SpeedReq", "port": 1, "path": "mymodel/SpeedReq" }],
  "rootOutports": [{ "name": "TorqueCmd", "port": 1, "path": "mymodel/TorqueCmd" }],
  "blocks": [{ "path": "mymodel/Controller/Sum1", "type": "Sum" }]
}
```

- `rootInports` / `rootOutports`: các Inport/Outport cấp root nằm trong slice —
  đây là interface mức system để đối chiếu với port trong ARXML.
- `blocks`: toàn bộ block thuộc slice (path đã map về model gốc).
- `<model>_slice_blocks.csv`: cùng danh sách block, dạng bảng để xem nhanh.

Tool 2 (ARXML requirement check) đọc `rootInports`/`rootOutports` để kiểm tra
output được sinh từ đúng các input yêu cầu trong requirement hay không.

## Lưu ý

- Export hoạt động bằng cách sinh sliced model tạm (`<model>_slice_tmp`),
  enumerate port/block rồi đóng lại — model gốc không bị thay đổi.
- API của object `slslicer` có thể khác nhẹ giữa các release MATLAB.
  Nếu lỗi ở `trace()` hoặc `exportPorts()`, xem `doc slslicer` và chỉnh
  tương ứng trong `SlicerCore.m` (đã đánh dấu các điểm gọi API).
