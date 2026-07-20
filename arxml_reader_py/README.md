# ARXML Reader Tool (Python)

Bản Python của `arxml_reader` (bản MATLAB giữ lại làm legacy). Đọc ARXML
AUTOSAR Classic 4.x: parse **toàn bộ** nội dung XML, trích xuất bảng typed,
mô hình hóa kết nối component dạng đồ thị.

## Yêu cầu

- Python 3.9+ — core chạy **thuần stdlib**, không cần cài gì.
- Optional (khuyến nghị):

```
pip install -r requirements.txt
# lxml       — parse nhanh hơn nhiều với file lớn (tự phát hiện, tự dùng)
# networkx + matplotlib — tab Graph trong GUI
```

## Cách dùng (GUI)

```
cd arxml_reader_py
python arxml_gui.py
```

- **Load File(s)** / **Load Folder** — nhiều file `.arxml` hoặc cả folder
  (quét đệ quy), merge qua AUTOSAR path.
- **Cây bên trái** — toàn bộ XML, lazy-load. Click node → tab **Details**:
  tag, SHORT-NAME, AR path, attributes (UUID, DEST...), text, danh sách con.
- **Tab Tables** — components / ports / interfaces / connectors / prototypes /
  datatypes / elements (hiển thị tối đa 5000 dòng, export CSV đủ hết).
- **Tab Graph** — chọn composition → **Draw**: node = prototype, edge =
  connector với label `fromPort -> toPort`. Delegation nối vào biên composition.
- **Export Tables** — ghi 7 bảng ra CSV.

## Cách dùng (headless / CI)

```python
from arxml_reader import ArxmlReader
r = ArxmlReader()
r.load(r"C:\proj\arxml_folder")            # hoặc list file
r.ports; r.connectors                       # list[dict]
node = r.find_by_ar_path("/Pkg/Swc/PortX")  # node bất kỳ
nodes, edges = r.connection_graph("TopComposition")
r.export_tables("out_dir")
```

CLI (cho pipeline):

```
python arxml_reader.py C:\proj\arxml --export out_dir
```

In summary (số element/component/port/connector) + ghi CSV — dùng làm bước
kiểm tra ARXML trong CI không cần license gì.

## Vai trò trong workflow tổng

Bảng `ports` + `connectors` là dữ liệu mức system cho tool 2 (requirement
check): đối chiếu `rootInports` / `rootOutports` từ JSON export của
`model_slicer` (MATLAB) với port + kết nối khai báo trong ARXML.
Contract giữa 2 phía là file JSON/CSV — không phụ thuộc ngôn ngữ.

## Lưu ý

- Parser hướng Classic 4.x; element lạ vẫn đọc đủ qua generic tree + bảng
  `elements`.
- `PASS-THROUGH-SW-CONNECTOR` (hiếm) chưa vào bảng connectors — vẫn xem được
  trong tree.
- Layout graph dùng spring layout; muốn đẹp kiểu layered như Simulink, cài
  Graphviz + pygraphviz rồi đổi `spring_layout` thành `nx.nx_agraph.graphviz_layout(g, prog="dot")`.
