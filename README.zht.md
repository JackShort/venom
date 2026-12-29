<div align="center">

<img src="docs/assets/venom.svg" alt="Venom" width="320">

**專為 [PsychoEngine](https://github.com/JackShort/PsychoEngine/tree/venom) 開發的 [Blood](https://github.com/anomalyco/blood) 編譯器分支。**

[快速開始](#快速開始) · [語言指南](docs/guide/README.md) · [範例](examples/README.md) · [編譯器擴充功能](compiler/pe_ext/)

</div>

<p align="center">
  <a href="README.md">English</a> |
  <a href="README.zh.md">简体中文</a> |
  <a href="README.zht.md">繁體中文</a>
</p>

Venom 將 `.blood` 原始碼編譯為原生程式碼或 WebAssembly。它新增了[向量和矩陣運算](std/math/vec.blood)，支援[嚴格的浮點運算](compiler/pe_ext/fp_strict.blood)以便重現模擬結果，還能透過[著色器編譯器](compiler/pe_ext/wgsl_shader.blood)將標有 `@shader` 的函式編譯為 WebGPU 使用的 WGSL 程式碼。

## 快速開始

請先安裝 Git、Bash、`curl`、`jq` 和 Clang 16 或更新版本。建置指令碼會自動下載並驗證指定版本的 Blood，無需另行執行 [Blood 安裝指令碼](https://blood-lang.org/install.sh)。

以下指令適用於搭載 Apple 晶片並執行 macOS 15 或更新版本的 Mac。在 Linux 上，請將 `macos-arm64` 換成 `linux-x86_64` 或 `linux-arm64`。

```sh
git clone --branch venom --single-branch https://github.com/JackShort/venom.git
cd venom

prefix="$HOME/.local/venom"
BLOOD_SEED_DIR="$prefix/seed" .github/release/seed.sh macos-arm64
BLOOD_SEED="$prefix/seed/blood" tools/bootstrap-venom.sh "$prefix"

export PATH="$prefix/bin:$PATH"
export BLOOD_STD_STORE="$prefix/std-store"
```

## 模擬一次移動

```sh
cd ..
venom new flight && cd flight
```

有些提示仍會顯示 `blood`。執行這些指令時，請將 `blood` 換成 `venom`。

將以下程式碼加到 `main.blood` 末尾，然後執行 `venom test`。編譯器禁止標有 [`@deterministic`](compiler/pe_ext/deterministic.blood) 的函式讀取系統時鐘，因此由呼叫端傳入經過的時間，單位為秒。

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
> Venom 尚處於早期開發階段。Blood 的所有權檢查器有[已知缺陷](.github/SECURITY.md#what-blood-does-and-doesnt-protect)。其加密和 TLS 實作尚未經過稽核，請勿在正式環境中使用。

[編譯目標](docs/targets.md) · [編譯器開發流程](docs/compiler-workflow.md) · [回報問題](https://github.com/JackShort/venom/issues) · [MIT 授權條款](LICENSE)
