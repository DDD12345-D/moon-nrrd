# moon-nrrd

MoonBit NRRD 读写库。解析 NRRD0005 头部并解码数据负载，也可对称地
序列化头部与编码数据负载。≤32 位值以 `Double` 载体按文件线性序
（sizes[0] = 最快轴）交换；64 位整型走原生 `Int64`/`UInt64` 全整数
路径（不经 Double）。核心层不做任何文件 IO——组装接口只返回字节/
字符串，文件名由宿主决定并与头声明保持一致。

## 安装与最小示例

按 [MoonBit 官方安装说明](https://www.moonbitlang.com/download) 安装工具链。
本仓库 CI 固定使用 `moonc v1.0.0-rc1+3c0520448`，可用 `moonc -v` 核对。
Linux 可用官方脚本安装该精确版本。

```sh
curl -fsSL https://cli.moonbitlang.com/install/unix.sh | bash -s -- '1.0.0-rc1+3c0520448'
moonc -v
```

在源码仓库和其他 Moon 工作区之外新建目录，准备以下三个文件。

`moon.mod`

```moonbit
name = "example/nrrd-reader"
```

`moon.pkg`

```moonbit
import { "DDD12345-D/moon-nrrd" @nrrd }
pkgtype(kind: "executable")
```

`main.mbt`

```moonbit
fn main raise {
  let file = b"NRRD0005\ntype: uint8\ndimension: 1\nsizes: 1\nencoding: raw\n\n\x2a"
  let (head, body) = @nrrd.split_header_body(file)
  let header = @nrrd.parse_header(@nrrd.bytes_to_ascii(head))
  let values = @nrrd.read_data(body, header)
  assert_eq(values, [42.0])
  println("PASS value=42")
}
```

在该目录安装已发布的固定版本并运行。JS 后端使用 Node.js，CI 固定为 24.21.0。

```sh
moon add DDD12345-D/moon-nrrd@0.6.1
moon run --target js .
moon run --target wasm .
```

两端均输出 `PASS value=42`。如需复现两个申报案例，请回到源码仓库根目录
运行 `moon run --target js cmd/case-probe`。

## 版本与支持范围

**0.6.1** 修复固定长度轴裁剪后的 `kinds`。完整保留的轴沿用原类别。
裁短后，若剩余分量符合另一标准类别，则写入该类别，否则写为 `???`。
例如 RGB 轴保留两个通道时写为 `???`，保留全部三个通道时仍为 `RGB-color`。

**0.6.0** 保留显式零跳过字段及其缺席状态，修复引号内水平制表符和字面
反斜杠的写回、头字段中的浮点特殊值、16 位整数别名、字段值中的 `:=`
以及空间方向标记校验。完整 `NrrdHeader` 字面量需按下文迁移说明补两个字段。

**0.5.1** 修复 Mooncakes 工具链下的 gzip 解码兼容问题。增量解码仍逐个
校验 gzip member 的 CRC-32 和 ISIZE，并保留串接 member 和逐文件跳过。

**0.5.0** 新增 LIST 写出、格式化文件名序列读写、逐文件跳过、64 位整数
与 block 裁切、九个标准元数据字段，以及 hex、gzip 和 bzip2。
上一版本 0.4.0 覆盖 raw/ASCII、内嵌和单文件分离读写、LIST 读取及原有
裁切操作。下列命令从仓库根目录执行。

- **类型**：int8 / uint8 / int16 / uint16 / int32 / uint32 / float / double
  经 `Double` 载体；int64 / uint64 经 `decode_int64` / `decode_uint64` /
  `encode_int64` / `encode_uint64`（raw / hex / gzip / bzip2 LE/BE + ascii，2^53+1、INT64_MIN/
  MAX、UINT64_MAX 逐值往返位精确已验证）；**block（标准定长不透明元素，
  规范 §5）经 `decode_block` / `encode_block` / `assemble_attached_blocks`
  / `assemble_detached_blocks`（`Array[Bytes]` 载体，raw / hex / gzip / bzip2 逐字节往返）**。
- **编码与布局**：raw、hex、gzip、bzip2（均支持 little/big endian）和 ASCII。支持内嵌、
  单文件分离、LIST 与格式化文件名序列读写，以及逐文件 line/byte skip。

  block + ascii 不兼容（规范 §5），拒绝。
- **多文件**：`data file: LIST [subdim]` 或 `data file: fmt min max step [subdim]`。
  逐片核对 raw、hex、gzip 或 bzip2 的字节数或 ASCII token 数，分片顺序沿用最快轴约定。
  一维数组省略 subdim 时每片一个元素。与 Teem 1.11.0 实测通过的序列模板为
  `%d`、`%3d`、`%03d` 和 `%%` 搭配 `%03d`。序列宽度上限 1024，
  展开文件名预算 1 MiB。`%+03d`、`%-3d`、`%.3d`、`%i`、`%u`、`%x`
  带范围时，库拒绝这些序列格式，Teem 在实测中将整段作为字面文件名。
  LIST 文件名保留首尾空格和行首井号。
- **读侧**：magic 整行严格比对（仅 `NRRD0005`）；标准字段按别名/大小写
  归一后唯一（重复即拒）；`key:=value` 按规范允许重复（后值覆盖），键值
  按 §1.2 反转义后保存；注释按原始行内容保存（零长度注释行按规范忽略）。
- **写侧**：`format_header` / `encode_data` / `assemble_attached` /
  `assemble_detached`（无 IO，attached/detached 对称写出）；
  `format_keyval_line` 提供 key:=value 规范转义工具。keyvals 与 comments
  随头回放（普通头部注释置尾，LIST 头部注释放在清单前。字段含义语义往返）。
- **元数据保真**：labels / kinds / centers / space units / sample units /
  measurement frame / key:=value / 注释 读入→写回逐项保真（按字段含义；
  注释按原文行内容）。已发布的 `NrrdHeader.metadata` 还保留 min/max、
  old min/old max、spacings、thicknesses、axis mins/axis maxs 与 units。
- **数据操作**：保维裁剪与降维切片支持 Double、Int64、UInt64 和定长
  block。同步更新尺寸和空间原点。切片移除 labels、kinds、centers 和
  directions 中被切轴的项，保留适用的世界坐标字段。

## 写侧值策略（G2 v2 §7.1）

- 整数类型：有限、整数值、在类型范围内，违例 raise 并指明值与类型，
  绝不静默截断；uint32 高半区（≥2^31）经 Int64 精确。
- float：存储值 = 最近 binary32（ties-to-even，`Float::from_double`；
  溢出饱和 ±inf，下溢保号到 ±0.0）；ASCII 特值判定作用于**缩窄后的
  存储值**（先缩窄再判零/无穷/NaN，负下溢如 -1.0e-50 输出 "-0.0"
  而非 "0"）；double 有限值与 -0.0 位精确。
- NaN：只承诺语义（nan==nan）；payload/signaling 位不承诺（js 后端已实测
  不稳定，见 tests/logs/write-reference-run-*.txt 的如实标注）。
- ASCII：整数走精确十进制 Int64 文本（不经有损浮点格式化）；float32 写
  **经读路径验证的最短往返串**（候选串用读端同款直接舍入解析器
  f32_direct_bits 逐 token 验回位型后输出）；double 写 binary64 最短
  往返串；特值 nan/inf/-inf/±0.0 单独语义测试。

## 写侧字符串策略（防注入，按规范转义）

- **v1 写契约：所有可写字符串仅 ASCII**（content / data file / labels /
  space units / space / kinds / key:=value 键与值）。非 ASCII 码点一律
  raise NrrdError 拒绝——绝不静默截断到低字节（U+010A 的低字节是 0x0A，
  截断会向头部注入换行/字段），补充平面字符的 UTF-16 遍历同样 raise
  而非 panic。
- `content` / `data file`：行内裸串；换行/回车/C0 控制符拒绝；首尾空白
  拒绝（读端会 trim，无法往返）。
- `labels` / `space units` / `units` 用双引号定界，仅 `\"` 转义。非末尾的
  字面反斜杠可读写。末尾反斜杠会转义闭合引号，因此写入时拒绝。
  引号内保留水平制表符，换行和其他 C0 控制符仍拒绝。
- `kinds` / `centers`：裸 token；token 内空白/引号/控制符拒绝。
- key:=value（`format_keyval_line`）：键与值均按规范 §1.2 转义 `\n` 与
  `\\`；键禁 `:=`（允许 `:`）、禁 `#` 开头（否则读回成注释）；分隔符前
  的首尾空格属于键的一部分、写回保留（规范 §1.2）；标准字段与同名
  自定义键共存（`type:=x` 与 `type: uint8` 互不影响）。标准字段的值可以
  包含字面 `:=`。以标准字段名及其分隔符开头的自定义键会被当作标准字段，
  写端拒绝这种有歧义的键，例如 `content: detail`。
- 未识别的 `field: desc` 在读取时忽略，写回省略。自定义 `key:=value`
  独立处理。注释保留有效行内容，写到普通头字段之后，LIST 的注释在
  文件清单之前。字段顺序和等价数值文本采用规范化写法。

## 已验证范围与复现命令

使用已安装的 MoonBit 工具链，从仓库根目录运行：

```sh
# LIST 分片重组及一维、raw block 回归
moon test --deny-warn --target js --package DDD12345-D/moon-nrrd --file list_test.mbt
moon test --deny-warn --target wasm --package DDD12345-D/moon-nrrd --file list_test.mbt

# LIST 写出、格式化序列读写及极值组合
moon test --deny-warn --target js --package DDD12345-D/moon-nrrd --file multi_file_test.mbt
moon test --deny-warn --target wasm --package DDD12345-D/moon-nrrd --file multi_file_test.mbt

# 生成可供外部读回的合成文件，先创建输出目录
mkdir b2-fixtures
moon run --target js cmd/multi-file-probe -- b2-fixtures

# 逐文件跳过与前缀写出
moon test --deny-warn --target js --package DDD12345-D/moon-nrrd --file skip_test.mbt
moon test --deny-warn --target wasm --package DDD12345-D/moon-nrrd --file skip_test.mbt
mkdir b3-fixtures
moon run --target js cmd/multi-file-probe -- b3-fixtures skip

# 64 位整数和定长 block 裁切，以及独立读回样本
moon test --deny-warn --target js --package DDD12345-D/moon-nrrd --file typed_data_test.mbt
moon test --deny-warn --target wasm --package DDD12345-D/moon-nrrd --file typed_data_test.mbt
mkdir b5-fixtures
moon run --target js cmd/multi-file-probe -- b5-fixtures crop

# 标准元数据，包含裁掉极值和逐轴元数据两组样本
moon test --deny-warn --target js --package DDD12345-D/moon-nrrd --file metadata_test.mbt
moon test --deny-warn --target wasm --package DDD12345-D/moon-nrrd --file metadata_test.mbt
mkdir d-fixtures
moon run --target js cmd/multi-file-probe -- d-fixtures metadata

# 前轮（0.3.0）案例：int64/uint64 无损读写（20/20）
moon test --deny-warn --target js --package DDD12345-D/moon-nrrd --file int64_test.mbt

# 案例 1：block 定长往返 + 5 类错误用例（9/9）
moon test --deny-warn --target js --package DDD12345-D/moon-nrrd --file block_test.mbt

# 案例 2：元数据往返 + 裁剪 + 切片轴字段对应（6/6）
moon test --deny-warn --target js --package DDD12345-D/moon-nrrd --file meta_case_test.mbt

# 复核追加：key:=value 完整文件往返回归（11/11，键首尾空格/同名键共存/
# 键值转义；含 source:=demo、`source :=demo`、`type:=demo` 三例）
moon test --deny-warn --target js --package DDD12345-D/moon-nrrd --file keyval_test.mbt

# 两案例可读实测报告（构造、输入、输出、逐项比对、错误消息）
moon run --target js cmd/case-probe
```

全量测试：`moon test --target js`、`moon test --target wasm`；
`moon check --deny-warn` 零告零错。

## 多文件 API

读取时先解析头部，再调用 `multi_file_names(header)`。宿主按返回顺序读取
各分片，交给 `read_multi_file_data(chunks, header)`，随后按类型
调用对应解码函数。写出时用对应的 `encode_*` 生成载荷，再调用
`assemble_multi_file(header, payload)`，把返回的头部及有序文件名和字节对
交给宿主写出。宿主负责解析路径和文件访问边界。LIST 写出时，标准字段、键值
和注释全部在 `data file: LIST` 之前。

## Hex 编码

hex 用两个大小写均可的十六进制字符表示一个原始字节。读端忽略空格、
制表符、换行、回车、垂直制表符和换页符。多字节数值沿用头部端序，
block 字节原序保留。编码器每行写入至多 70 个十六进制字符，最后一行
也以 LF 结束。LIST 和序列写出时，每片按自己的数据长度单独换行。

`read_data`、`read_int64`、`read_uint64`、`read_block` 和
`read_multi_file_data` 读满每个文件声明的字节后忽略尾部。hex 的
`decode_*`、严格分片重组及写入入口要求声明的数据后只有空白。
单文件低层组装接口接收预编码载荷，校验后保留原载荷文本。

```sh
mkdir -p hex-fixtures
moon run --target js cmd/multi-file-probe -- hex-fixtures hex
moon run --target js cmd/probe -- hex-fixtures/hex-u64-big.nrrd hex-fixtures/hex-mixed-list.nhdr
```

## Gzip 编码

`gzip` 与 `gz` 读作同一编码，写出使用 `gzip`。每个文件各自解压，
允许串接 gzip member，并校验各 member 的 CRC-32 与 ISIZE。先跳过
物理文件中的 `line skip` 行，再解压并跳过解压结果开头的 `byte skip`
个字节。写出时行前缀留在 gzip 外，字节前缀压入各自的 member。

常规文件读取保留声明的数据，校验后丢弃超出的解压字节。
严格 `decode_*`、分片重组和组装要求解压后的数据长度恰好符合声明。
压缩流结束后的非 member 字节会报错。所有分片的数据合计上限为 128 MiB，
读侧解压后跳过的前缀合计上限为 16 MiB，元素预算仍适用。

```sh
mkdir -p gzip-fixtures
moon run --target js cmd/multi-file-probe -- gzip-fixtures gzip
moon run --target js cmd/probe -- gzip-fixtures/gzip-u64-big.nrrd gzip-fixtures/gzip-block-list.nhdr
```

## Bzip2 编码

读端接受 `bz2` 和 `bzip2`，写出使用 `bzip2` 与 `BZh1` 标记。
四种文件布局沿用 gzip 的跳过规则及 128 MiB 数据、16 MiB 前缀预算。
读端接受 `BZh1` 至 `BZh9`，验证每个压缩块的 CRC 和每个流的合并 CRC，
支持一个流内的多个块，也支持同一文件串接多个流。常规读取校验后
丢弃超出的明文，严格读取要求声明长度；压缩流外的尾随内容会报错。
历史随机化块会显式报错。

NRRD 的读写、布局、裁切和空间元数据由本项目实现。gzip 使用
`moonbitlang/core/compress/gzip`。同步 bzip2 编解码器适配自
`bikallem/compress v0.3.4`，遵循 Apache-2.0。固定提交、许可和修改说明
见 [bzip2 许可与改动](internal/bzip2/NOTICE.md)。

```sh
mkdir -p bzip2-fixtures
moon run --target js cmd/multi-file-probe -- bzip2-fixtures bzip2
moon run --target js cmd/probe -- bzip2-fixtures/bzip2-u64-big.nrrd bzip2-fixtures/bzip2-block-list.nhdr
```

## 跳过规则

内嵌从头部终止空行之后起算，分离布局在每个数据文件重新起算。普通跳过先按
LF 或 CRLF 跳行。gzip 和 bzip2 都在解压后跳字节，其他编码直接跳字节。raw 的 `byte skip: -1` 按本片的尺寸和类型宽度
从文件末尾定位，line skip 不影响定位。

多文件的 `read_multi_file_data` 只取声明的数据，允许正向定位后的尾部
内容。`reassemble_multi_file_data` 和 `reassemble_list_data` 保留严格的
分片长度与 token 数校验。两者均返回紧凑数据，按原头部解码时跳过规则已经应用。
内嵌和单文件分离用 `read_data`、`read_int64` 或 `read_uint64` 接收原始
数据字节，跳过前缀后读取声明数量的值。原有 `decode_*` 的 ASCII 载荷入口
仍校验完整 token 数。

`encode_*` 输出紧凑数据。`assemble_attached_payload`、
`assemble_detached_payload` 和 `assemble_multi_file` 保留 skip 值，
按文件写入 LF 行填充和零字节填充，单次组装的填充预算为 16 MiB。raw 的
`-1` 仍从末尾定位，组装时保留声明的行填充以便兼容先跳行的外部读者。

## 已知口径边界

- **ASCII float32 正确舍入契约**：解析路径为 **decimal → binary32 直接
  正确舍入**（nearest、ties-to-even，无 binary64 中间步；大整数定点
  舍入实现，单一最终舍入）。对 **≤64 字节的任意十进制 token 全称
  正确舍入**；原 decimal → binary64 → binary32 两步解析的双重舍入
  反例（`tests/fixtures/double_rounding_case.json` 中 token）现按直接
  舍入给出 0x3f800001，行为由此改变。独立精确参考（整数/有理构造）
  与边界电池见 `tests/reference_f32.py`、`tests/f32_tokens.txt`。
  >64 字节 token 超出契约范围，读端拒绝（见下条）。
- **ASCII token 长度上限 64 字节是读端实现限制**（流式解析的单 token
  工作内存上限），不是 NRRD 格式非法判定；写侧输出 token 均远短于上限。
- **分配预算**（元素数 ≤ 2^24，可注入 `budget~`）是分配前的防御性下限，
  只约束元素个数，不是 OOM 不可能性证明——峰值内存可能超过 count×8
  字节。512 MiB 输入上限是宿主建议值，不是 wasm 安全证明。
- **写侧只生成 NRRD0005**；detached 文件名由宿主指定，核心仅回写
  `data file` 声明，路径安全与"名实一致"是宿主责任。
- pynrrd 使用 POSIX shlex，可能把连续两个反斜杠折叠为一个，含这类
  标签的文件在两实现间可能读出不同的字符串。
- `line skip: 0` 和 `byte skip: 0` 各自保留出现状态。原头省略的零值
  写回继续省略，两种写法均从相同的数据位置读取。
- **元数据往返是语义往返而非字节复刻**：写回字段序为 canonical 序
  （规范 §1.5 允许"up to field specification ordering"）；空间向量/
  measurement frame 数值文本规范化为 `x.0` 十进制（如 `(1.0,0.0)`，
  解析值不变）；注释按原文行内容保真但统一置于头部末尾；key:=value
  转义按 §1.2 重新生成（值语义稳定，原始转义拼写可能规范化）。

## 标准元数据

`NrrdHeader.metadata` 为可选的 `NrrdMetadata`。缺席的字段保持缺席。
逐轴数值列表里的 `None` 表示未知轴项，写回为 `nan`，显式全未知的列表也可
保留。标量 `nan` 归为缺席。带有效方向的轴使用世界坐标系，已知 spacings、
端点和非空逐轴 units 只能用于没有方向的轴。thicknesses 可与方向共存。

裁剪和切片省略旧的当前 min/max，保留 old min/old max。裁剪保留间距和厚度，
按 node 的 `N−1` 个区间或 cell 的 `N` 个区间推导两端。单侧端点可按给定
间距平移。原本未知的端点保持未知，移动但无法推导的端点写成 `nan`，未移动的
端点照原值保留。切片删除对应轴的 spacings、thicknesses、端点和 units，
space units 仍按世界坐标分量保留。

### 从 0.4.0 迁移

逐字段构造 `NrrdHeader::{…}` 时补上 `metadata: None`。从 0.5.1 迁移的
完整字面量还需补上 `line_skip_zero_explicit: false` 和
`byte_skip_zero_explicit: false`。如需显式写零，将对应标记置为 `true`。
`line_skip` 和 `byte_skip` 仍为整数，缺席与显式零的有效跳过量均为零。
原有代码若从
`parse_header` 获得头部，可继续直接使用。需要设置新字段时，用
`NrrdMetadata::empty()` 构造起点，按需更新字段，再把元数据赋给
`metadata: Some(…)`。已有元数据时，可直接更新其中所需的字段。

运行 `moon run --target js cmd/crop-example` 验证完整字面量示例。输出
尺寸为 `1 2 2`，原点为 `11.5 -3 2.5`，数值为 `110 120 111 121`。

## 数据裁剪（crop_data）

```moonbit
// 创建数据集：头 + 值（文件线性序，sizes[0] 最快）
let d = NrrdData::{ header: hdr, values: vals }
// 保维裁剪：start=(1,1,0), size=(1,2,2)
// 输出 sizes=(1,2,2)，origin 同步偏移
let result = crop_data(d, [1, 1, 0], [1, 2, 2])
// result.header.space_origin = 原 origin + Σ start[i]·dir[i]
// result.values = 原值子集（first-axis-fastest 线性序）
```

- 参数为 `start + size`（非半开区间），逐轴校验边界与溢出安全。
- 完整空间信息时 origin 同步偏移；非空间轴（direction=none）不偏移。
- 无空间信息可操作；部分空间信息在数据操作层明确拒绝。
- 输入不可变；输出预算在分配前检查。
- 完整示例：`cmd/crop-example/`。

## 数据切片（slice_data）

```moonbit
// 降维切片：固定 axis=0 的 index=1，去掉该数组轴
// 输入 3D → 输出 2D，其余轴保持 sizes[0] 最快
let result = slice_data(d, 0, 1)
// result.header.sizes = 去掉 axis 0 后的尺寸
// result.header.space_origin = 原 origin + 1·direction[0]
// result.values = 原值子集（剩余轴 first-axis-fastest 线性序）
```

- 固定一个轴的 index 并去掉该数组轴，保留其余轴相对顺序。
- 完整空间信息时 `origin' = origin + index·direction[axis]`；none 轴不偏移。
- 删除 sizes/labels/kinds/directions 对应轴项；space/space_dimension/space_units 不随数组轴删除。
- 1D 切成 0D 明确拒绝；无空间信息可操作；部分空间信息拒绝。
- 完整示例：`cmd/slice-probe/`（含 pynrrd 外部读回）。

## 64 位整数与定长块裁切

`crop_int64` / `slice_int64` 接受 `Array[Int64]`，无符号类型用
`crop_uint64` / `slice_uint64`，定长 block 用 `crop_block` /
`slice_block`。这些入口接受头部和按轴 0 最快顺序排列的值，返回
`(新头部, 新值数组)`。整数贯穿原生载体，block 以完整字节块为单位选取。
从 LIST 或序列裁切后，输出头部移除源分片布局，宿主可直接写为内嵌文件。

~~~moonbit
let values = read_int64(body, header)
let (cropped, cropped_values) = crop_int64(header, values, [1, 1], [2, 2])
let file = assemble_attached_payload(cropped, encode_int64(cropped_values, cropped))
~~~

## 测试

仓库内离线可复现：`tests/`（样例生成器、golden、离线回归、pynrrd 外部
对照、写端 48 格取证流水线）与嵌入式测试（js/wasm 双后端）。用法见
`tests/README.md`。

## 来源与许可

本项目开发使用了 AI 辅助。项目采用 Apache-2.0 许可（见 `LICENSE`）。
外部对照依赖 pynrrd（MIT）/ numpy（BSD-3-Clause）
仅用于开发期校验，不参与运行时。
