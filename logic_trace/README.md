# Logic Trace — trace outport ngược về input

Chọn một **Outport ở mức system** trong Simulink model, tool đi ngược signal graph
để trả lời: *output này được sinh ra từ những input nào, qua logic nào*.

Điểm khác so với model slicing thông thường là **luật collapse**: nếu một tín hiệu
đã được expose ra một Outport khác cùng cấp, tool dừng tại đó và ghi
`derivedFrom` thay vì trace lại phần logic đã thuộc về Outport kia.

```
A ──┐
    ├─(+)── C ────► Outport C
B ──┘        │
             └──(+1)──► Outport D
```

Trace `D`:

| | Không collapse | Có collapse (mặc định) |
|---|---|---|
| `inports` | A, B | *(không có)* |
| `derivedFrom` | — | C |
| `localBlocks` | Outport D, Sum1, Const, AddAB | Outport D, Sum1, Const |

Nghĩa là `D = f(C)`. Muốn xem `C` sinh ra từ đâu thì trace riêng `C` — chain
`D → C → A,B` ghép lại từ hai kết quả. Với `Trace All` thì cả interface được
trace một lượt và chain đã có sẵn.

## Yêu cầu

- MATLAB R2021a trở lên
- **Simulink** — hết. Không cần Simulink Check, không compile model.

## Kiểm tra nhanh

Chưa có model thật thì dựng model demo — nó chứa đúng case trong hình trên,
cộng thêm một nhánh đi qua Goto/From và subsystem:

```matlab
addpath('logic_trace');
make_demo_model;        % tạo + mở model 'logic_trace_demo'
trace_gui
```

Trace từng outport, kết quả phải khớp:

| Outport | `inports` | `derivedFrom` |
|---|---|---|
| `C` | A, B | — |
| `D` | — | C |
| `F` | — | C |
| `G` | E | — |

`F` là case đáng chú ý: tín hiệu đi từ `AddAB` qua `Goto sigC` → `From sigC`
nằm trong subsystem `Filter` → Gain → ra ngoài. Collapse vẫn nhận ra nó là
cùng một tín hiệu với `C`.

## Cách dùng (GUI)

```matlab
addpath('logic_trace');   % chạy từ thư mục gốc repo
trace_gui
```

1. Mở model Simulink → bấm **Refresh** → chọn model trong ô **Model**.
2. **Scope** = system chứa các port giao diện. Mặc định là model root.
   Nếu logic nằm trong một subsystem (kiểu AUTOSAR SWC: `mymodel/EVCC_SWC`),
   mở subsystem đó trong Simulink editor rồi bấm **Use current system**.
   Chỉ Inport/Outport nằm **trực tiếp** trong scope mới được coi là port
   mức system — đây là các port sẽ đối chiếu với ARXML.
3. Chọn một outport trong danh sách → **Trace**.
   - Cam = logic riêng của outport này (`localBlocks`).
   - Cyan = outport cùng cấp mà nó được dẫn xuất từ (`derivedFrom`).
     Muốn mở rộng nhánh đó thì chọn chính outport cyan rồi Trace tiếp.
   - Phần còn lại của model bị làm mờ (`fade`) nếu tick **Fade unrelated
     blocks** — bỏ tick nếu model lớn và thấy chậm.
4. **Trace All** — trace toàn bộ outport ở mức scope trong một lượt
   (không highlight, chỉ log + giữ kết quả để export).
5. **Clear highlight** — trả model về màu bình thường.
6. **Export (JSON + CSV)** — ghi kết quả lần trace gần nhất.

Bỏ tick **Collapse at sibling outports** để quay về trace đầy đủ tới tận input.

### Model AUTOSAR dùng In/Out Bus Element

Tên block của In/Out Bus Element là auto (`InBusElement1`, `OutBusElement2`…),
không nói lên tín hiệu nào. GUI hiện `PortName.Element` — đúng cặp
port/data-element mà AUTOSAR map sang ARXML, ví dụ `PpTorque.TorqueCmd`.
Port pass nguyên bus (`Element` rỗng) thì chỉ hiện `PortName`. Áp dụng cho
danh sách outport và cho dòng `inputs` / `derived from` trong log.

Export JSON/CSV vẫn giữ `name` = tên block như cũ — format chưa đổi.

## Cách dùng (headless — không GUI)

Dùng cho pipeline tự động (bước 4 trong `CLAUDE.md`):

```matlab
load_system('mymodel');
eng = TraceEngine('mymodel');
eng.Scope = 'mymodel/EVCC_SWC';      % bỏ dòng này nếu port nằm ở model root

res = eng.traceOutport('mymodel/EVCC_SWC/TorqueCmd');
disp(eng.summary(res));

results = eng.traceAllOutports();     % cả interface
[jsonFile, csvFile] = eng.exportTrace('trace_export', results);

delete(eng);
```

Tắt collapse: `eng.CollapseAtOutport = false;` trước khi trace.
Tắt làm mờ block ngoài slice: `eng.FadeOthers = false;` trước khi `eng.hilite()`.

## Format export (contract cho tool ARXML)

`<model>_logic_trace.json`:

```json
{
  "model": "evcc",
  "scope": "evcc/EVCC_SWC",
  "collapse": true,
  "generatedOn": "2026-07-26 10:00:00",
  "outports": [
    {
      "outport":     { "name": "TorqueCmd", "port": 2, "path": "evcc/EVCC_SWC/TorqueCmd" },
      "inports":     [ { "name": "SpeedReq", "port": 1, "path": "evcc/EVCC_SWC/SpeedReq" } ],
      "derivedFrom": [ { "name": "TorqueRaw", "port": 1, "path": "evcc/EVCC_SWC/TorqueRaw" } ],
      "localBlocks": [ { "path": "evcc/EVCC_SWC/Sat1", "type": "Saturate" } ],
      "opaqueBlocks": [],
      "delayBlocks":  [],
      "warnings":     []
    }
  ]
}
```

| Field | Ý nghĩa |
|---|---|
| `inports` | Inport mức system mà walk chạm tới. Đây là tập input để đối chiếu với requirement. |
| `derivedFrom` | Outport cùng cấp mà tín hiệu đã được expose — dependency ở mức port, không phải block. |
| `localBlocks` | Block thuộc phần logic riêng của outport này. Không bao gồm phần đã thuộc `derivedFrom`. |
| `opaqueBlocks` | Block không walk được bên trong (xem Giới hạn). Dependency của chúng là over-approximate. |
| `delayBlocks` | Block có state (Unit Delay, Memory, Integrator...) — dependency vẫn tính nhưng trễ một bước. |
| `warnings` | Input hở, Goto không có Goto tương ứng, walk vượt ra ngoài scope. |

`inports` giữ đúng thứ tự port của interface (port 1, 2, …).
`<model>_logic_trace.csv` là bảng tóm tắt một dòng một outport, để xem nhanh.

Tool ARXML đọc `inports` + `derivedFrom` để kiểm tra output có được dẫn xuất từ
đúng tập input mà requirement yêu cầu hay không. Vì `derivedFrom` cắt bớt phần
logic dùng chung, mỗi outport chỉ cần verify phần **incremental** của nó —
không phải verify lại logic đã verify qua outport khác.

## Cách hoạt động

`ModelGraph.m` — connectivity tĩnh, đọc từ model đã lưu (`get_param`), không compile:

- line + branch (`LineChildren`, vì trunk của line rẽ nhánh có `DstPortHandle == -1`)
- xuyên subsystem: Outport bên trong ↔ port của subsystem cha, và ngược lại
- `Goto`/`From` và `Data Store Write`/`Read` được index theo tag/tên một lần khi
  khởi tạo — đây là các cạnh không đi qua line

`TraceEngine.m` — BFS ngược từ Outport gốc:

1. Từ mỗi input port lấy source port của nó.
2. Kiểm tra boundary: `signalOutports()` lan **chỉ qua hop ảo** (branch,
   Inport/Outport của subsystem, Goto/From). Mọi Outport chạm được bằng đường
   này mang **đúng cùng một giá trị** — đó là lý do collapse là đúng chứ không
   phải xấp xỉ. Gặp block tính toán thật thì dừng.
3. Không phải boundary thì expand ngược qua block theo `BlockType`.
4. Visited set theo port handle → không lặp vô hạn với feedback loop.

Enable/Trigger/Ifaction/Reset cũng được tính là dependency: chúng quyết định
block có sinh giá trị hay không.

## Giới hạn đã biết

- **Block không walk được bên trong** — Stateflow chart, MATLAB Function,
  S-Function, Model reference. Xử lý theo hướng **over-approximate**: mọi input
  của block được coi là ảnh hưởng tới mọi output. Báo dư dependency, không bao
  giờ sót. Liệt kê trong `opaqueBlocks` để người review tự đánh giá.
  Cách phát hiện: descend vào subsystem mà không thấy Inport/Outport con nào.
- **Bus / Mux** — Bus Creator, Bus Selector, Mux, Demux được coi là block
  thường: mọi input ảnh hưởng mọi output. Nếu `D` chỉ dùng một field của bus `C`
  thì vẫn báo `D` phụ thuộc `C`. Đúng hướng nhưng thô.
- **In/Out Bus Element** — nhiều block cùng một `Port`, mỗi block một element.
  Đi ngược qua output port của subsystem gom **tất cả** element của port đó
  (over-approximate, không sót). Chiều xuôi thì ngược lại: luật collapse dừng
  tại port kiểu này, vì một element không phải cùng giá trị với cả bus —
  collapse ở đó sẽ sai. Hệ quả: `derivedFrom` có thể thiếu, `inports` không.
- **Variant Subsystem** — walk tĩnh chỉ đi theo đường dây đang nối, không
  enumerate hết các variant choice.
- **Goto scope** — tag `local` được ưu tiên match cùng cấp; `scoped`/`global`
  fall back sang toàn bộ model. Không đọc Goto Tag Visibility block.
- **Physical modeling** (Simscape, port LConn/RConn) — không hỗ trợ.
- **Collapse có thể vòng** — nếu `D → C` và `C → D` (qua delay), hai kết quả
  trace tham chiếu lẫn nhau. Engine không tự phát hiện; tool phía sau nên
  check cycle trên đồ thị `derivedFrom` khi ghép chain.

## Quan hệ với `model_slicer/`

`model_slicer/` (dùng `slslicer` của Simulink Check) là bản trước, chỉ highlight
slice quanh một block bất kỳ, không có luật collapse và cần license Simulink
Check. Component này thay thế nó cho workflow requirement-trace. Giữ lại
`model_slicer/` nếu vẫn cần trace up/down quanh một block giữa model.
