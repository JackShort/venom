<div align="center">

<img src="docs/assets/venom.svg" alt="Venom" width="320">

**专为 [PsychoEngine](https://github.com/JackShort/PsychoEngine/tree/venom) 开发的 [Blood](https://github.com/anomalyco/blood) 编译器分支。**

[快速开始](#快速开始) · [语言指南](docs/guide/README.md) · [示例](examples/README.md) · [编译器扩展](compiler/pe_ext/)

</div>

<p align="center">
  <a href="README.md">English</a> |
  <a href="README.zh.md">简体中文</a> |
  <a href="README.zht.md">繁體中文</a>
</p>

Venom 将 `.blood` 源文件编译为原生代码或 WebAssembly。它新增了[向量和矩阵运算](std/math/vec.blood)，支持[严格的浮点运算](compiler/pe_ext/fp_strict.blood)以便复现模拟结果，还能通过[着色器编译器](compiler/pe_ext/wgsl_shader.blood)将标有 `@shader` 的函数编译为 WebGPU 使用的 WGSL 代码。

## 快速开始

请先安装 Git、Bash、`curl`、`jq` 和 Clang 16 或更高版本。构建脚本会自动下载并校验指定版本的 Blood，无需另行运行 [Blood 安装脚本](https://blood-lang.org/install.sh)。

以下命令适用于搭载 Apple 芯片并运行 macOS 15 或更高版本的 Mac。在 Linux 上，请将 `macos-arm64` 替换为 `linux-x86_64` 或 `linux-arm64`。

```sh
git clone --branch venom --single-branch https://github.com/JackShort/venom.git
cd venom

prefix="$HOME/.local/venom"
BLOOD_SEED_DIR="$prefix/seed" .github/release/seed.sh macos-arm64
BLOOD_SEED="$prefix/seed/blood" tools/bootstrap-venom.sh "$prefix"

export PATH="$prefix/bin:$PATH"
export BLOOD_STD_STORE="$prefix/std-store"
```

## 模拟一次移动

```sh
cd ..
venom new flight && cd flight
```

有些提示仍会显示 `blood`。运行这些命令时，请将 `blood` 换成 `venom`。

将以下代码添加到 `main.blood` 末尾，然后运行 `venom test`。编译器禁止标有 [`@deterministic`](compiler/pe_ext/deterministic.blood) 的函数读取系统时钟，因此由调用方传入经过的时间，单位为秒。

```rust
@deterministic
pub fn advance(position: Vec3, velocity: Vec3, dt: f32) -> Vec3 {
    position + velocity * dt
}

test "a ship moves two meters in half a second" {
    let start = Vec3.new(0.0, 1.0, 0.0)
    let velocity = Vec3.new(4.0, 0.0, 0.0)
    assert advance(start, velocity, 0.5) == Vec3.new(2.0, 1.0, 0.0)
}
```

> [!WARNING]
> Venom 尚处于早期开发阶段。Blood 的所有权检查器存在[已知缺陷](.github/SECURITY.md#what-blood-does-and-doesnt-protect)。其加密和 TLS 实现尚未经过审计，请勿在生产环境中使用。

[编译目标](docs/targets.md) · [编译器开发流程](docs/compiler-workflow.md) · [反馈问题](https://github.com/JackShort/venom/issues) · [MIT 许可证](LICENSE)
