#!/usr/bin/env bash
# 为 Android (arm64-v8a) 交叉编译：
#   1) x264 / x265 / lame / opus / libwebp 静态库
#   2) ffmpeg + ffprobe 静态可执行文件
#   3) libffmpegpp.so (C++ 后端)
# 所有中间产物与缓存放在缓存根目录（默认 sdb2 的 android-build）。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/env.sh"

BUILD="${FFMPEGPP_CACHE}"
NDK="${NDK_HOME}"
TOOLCHAIN=$NDK/toolchains/llvm/prebuilt/linux-x86_64
SYSROOT=$TOOLCHAIN/sysroot
PREFIX=$BUILD/prefix  # Keep the shared NDK read-only; all .pc paths are absolute.
API=26
JOBS="${JOBS:-2}"

mkdir -p $BUILD/src $BUILD/binwrap $BUILD/dist
cd $BUILD/src

log() { echo "[$(date +%H:%M:%S)] $*"; }

# ── 工具链包装 ──
# 注意：本机 NDK 的 aarch64-linux-android26-clang 包装脚本是"自执行"递归
# 死循环（被改动过）。必须直接用真实 clang/clang++ 二进制并显式
# --target=aarch64-linux-android<API>；*-gcc / *-g++ / *-cc 提供给
# x264/lame/opus 等 configure 使用。
log "preparing binwrap"
for t in ar ranlib nm strip as strings; do
  ln -sf $TOOLCHAIN/bin/llvm-$t $BUILD/binwrap/aarch64-linux-android-$t
done
cat > $BUILD/binwrap/aarch64-linux-android-gcc <<EOF
#!/bin/sh
exec $TOOLCHAIN/bin/clang --target=aarch64-linux-android${API} "\$@"
EOF
cat > $BUILD/binwrap/aarch64-linux-android-g++ <<EOF
#!/bin/sh
exec $TOOLCHAIN/bin/clang++ --target=aarch64-linux-android${API} "\$@"
EOF
cat > $BUILD/binwrap/aarch64-linux-android-cc <<EOF
#!/bin/sh
exec $TOOLCHAIN/bin/clang --target=aarch64-linux-android${API} "\$@"
EOF
chmod +x $BUILD/binwrap/aarch64-linux-android-gcc \
          $BUILD/binwrap/aarch64-linux-android-g++ \
          $BUILD/binwrap/aarch64-linux-android-cc
export PATH=$BUILD/binwrap:$PATH

CC=$BUILD/binwrap/aarch64-linux-android-gcc
CXX=$BUILD/binwrap/aarch64-linux-android-g++
CFLAGS_COMMON="--sysroot=$SYSROOT -O2 -fPIC"

# fetch [--sha256 <hex>] <outfile> <url...> —— 下载源码包，校验 magic bytes
# 判定"真实压缩包"；带 --sha256 时还要求归档内容精确匹配，且缓存命中同样复核。
# 失败时清理残缺文件并依次尝试备用源。仅靠 curl -f 不够：服务器有时会返回
# HTTP 200 + HTML 错误页（前几 KB 是小 HTML），此时 tar 会直接报错。
sha256_matches() {
  local expected="$1" file="$2" actual
  actual="$(sha256sum "$file" | awk '{print $1}')" || return 1
  [[ "$actual" == "$expected" ]]
}
fetch() {
  local expected_sha256=""
  if [[ "${1:-}" == "--sha256" ]]; then
    expected_sha256="$2"
    shift 2
  fi
  local out="$1"; shift
  local urls=("$@")
  for attempt in 1 2 3 4; do
    for url in "${urls[@]}"; do
      # 已有且校验通过的压缩包直接复用（配合 actions/cache 缓存 src/）。
      if [ -f "$out" ] && is_valid_archive "$out" &&
         { [ -z "$expected_sha256" ] || sha256_matches "$expected_sha256" "$out"; }; then
        log "cached $out"
        return 0
      fi
      rm -f "$out"   # 残缺/无效/摘要不符文件先清掉，避免坏响应被误判为缓存
      log "downloading $out (attempt $attempt): $url"
      if curl -fSL --retry 3 --retry-delay 3 -o "$out" "$url" &&
         is_valid_archive "$out" &&
         { [ -z "$expected_sha256" ] || sha256_matches "$expected_sha256" "$out"; }; then
        log "ok: $out ($(wc -c < "$out") bytes)"
        return 0
      fi
      rm -f "$out"
      log "download failed or checksum mismatch, trying next source..."
      sleep 3
    done
  done
  echo "DOWNLOAD FAILED: $out" >&2
  exit 1
}

# is_valid_archive <file> —— 按文件头判断是否为 gzip/bzip2/xz/tar 压缩包，
# 防止把服务器返回的 HTML 错误页当作源码包解压。
is_valid_archive() {
  local f="$1" magic
  [ -f "$f" ] || return 1
  magic="$(head -c 6 "$f" | od -An -tx1 | tr -d ' \n')"
  case "$magic" in
    1f8b*)    return 0 ;;  # gzip
    425a*)    return 0 ;;  # bzip2  (BZh)
    fd377a*)  return 0 ;;  # xz
    75657461*) return 0 ;; # tar (ustar)
    *)        return 1 ;;
  esac
}

# ── 1. x264 ──
# Pin both mirrors to the same upstream commit and verify the archive bytes.
X264_COMMIT="0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee"
X264_SHA256="d0967a1348c85dfde363bb52610403be898171493100561efa0dd05d5fd1ae50"
X264_STAMP="$PREFIX/lib/libx264.a.ffmpegpp-source"
X264_SOURCE_ID="$X264_COMMIT:$X264_SHA256"
if [ ! -f "$PREFIX/lib/libx264.a" ] || [ ! -f "$X264_STAMP" ] ||
   [ "$(cat "$X264_STAMP" 2>/dev/null || true)" != "$X264_SOURCE_ID" ]; then
  fetch --sha256 "$X264_SHA256" x264.tar.gz \
    "https://code.videolan.org/videolan/x264/-/archive/$X264_COMMIT/x264-$X264_COMMIT.tar.gz" \
    "https://codeload.github.com/mirror/x264/tar.gz/$X264_COMMIT"
  rm -rf x264 && mkdir x264 && tar xf x264.tar.gz -C x264 --strip-components=1
  cd x264
  log "building x264"
  ./configure --prefix=$PREFIX --host=aarch64-linux-android \
      --cross-prefix=aarch64-linux-android- --sysroot=$SYSROOT \
      --enable-static --disable-cli --disable-asm \
      --extra-cflags="$CFLAGS_COMMON" > $BUILD/x264.log 2>&1
  make -j$JOBS >> $BUILD/x264.log 2>&1
  make install >> $BUILD/x264.log 2>&1
  printf '%s\n' "$X264_SOURCE_ID" > "$X264_STAMP"
  cd $BUILD/src
  log "x264 done"
else
  log "x264 cached"
fi

# ── 2. x265 ──
if [ ! -f $PREFIX/lib/libx265.a ]; then
  fetch x265.tar.gz "https://bitbucket.org/multicoreware/x265_git/downloads/x265_3.6.tar.gz"
  rm -rf x265 && mkdir x265 && tar xf x265.tar.gz -C x265 --strip-components=1
  log "building x265"
  cmake -S x265/source -B x265/build -G "Unix Makefiles" \
      -DCMAKE_TOOLCHAIN_FILE=$NDK/build/cmake/android.toolchain.cmake \
      -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-${API} \
      -DCMAKE_BUILD_TYPE=Release -DENABLE_SHARED=OFF -DENABLE_CLI=OFF \
      -DENABLE_ASSEMBLY=OFF \
      -DCMAKE_INSTALL_PREFIX=$PREFIX -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
      > $BUILD/x265.log 2>&1
  cmake --build x265/build -j$JOBS >> $BUILD/x265.log 2>&1
  cmake --install x265/build >> $BUILD/x265.log 2>&1
  log "x265 done"
else
  log "x265 cached"
fi

# ── 3. lame ──
# 缓存守卫与 libwebp 同款自愈模式：静态库、头文件、pc 三者任一缺失即重建。
# ffmpeg n8.0 对 libmp3lame 的探测是 <lame/lame.h> + -lmp3lame；
# 而 lame 默认只装 include/lame/lame.h，且不保证安装 .pc —— 这里统一兜底。
if [ ! -f $PREFIX/lib/libmp3lame.a ] || [ ! -e $PREFIX/include/lame/lame.h ]; then
  fetch lame.tar.gz "https://downloads.sourceforge.net/project/lame/lame/3.100/lame-3.100.tar.gz"
  rm -rf lame && mkdir lame && tar xf lame.tar.gz -C lame --strip-components=1
  cd lame
  log "building lame"
  ./configure --host=aarch64-linux-android --prefix=$PREFIX \
      --disable-shared --enable-static --disable-frontend --disable-decoder \
      --disable-assembler --disable-rpath \
      CC=$CC "CFLAGS=$CFLAGS_COMMON" > $BUILD/lame.log 2>&1
  make -j$JOBS >> $BUILD/lame.log 2>&1
  make install >> $BUILD/lame.log 2>&1
  cd $BUILD/src
  log "lame done"
else
  log "lame cached"
fi

# 无条件确保 libmp3lame.pc 存在且指向当前 PREFIX（旧缓存迁移 NDK 时
# prefix 变化会导致旧 .pc 指向失效路径，pkg 探测随之失败）。
mkdir -p $PREFIX/lib/pkgconfig
cat > $PREFIX/lib/pkgconfig/libmp3lame.pc <<EOF
prefix=$PREFIX
exec_prefix=\${prefix}
libdir=\${exec_prefix}/lib
includedir=\${prefix}/include

Name: libmp3lame
Description: MP3 encoding library
Version: 3.100
Cflags: -I\${includedir}
Libs: -L\${libdir} -lmp3lame
Libs.private: -lm
EOF

# ── 4. opus ──
if [ ! -f $PREFIX/lib/libopus.a ]; then
  fetch opus.tar.gz "https://github.com/xiph/opus/releases/download/v1.5.2/opus-1.5.2.tar.gz"
  rm -rf opus && mkdir opus && tar xf opus.tar.gz -C opus --strip-components=1
  cd opus
  log "building opus"
  ./configure --host=aarch64-linux-android --prefix=$PREFIX \
      --disable-shared --enable-static --disable-doc --disable-extra-programs \
      CC=$CC "CFLAGS=$CFLAGS_COMMON" > $BUILD/opus.log 2>&1
  make -j$JOBS >> $BUILD/opus.log 2>&1
  make install >> $BUILD/opus.log 2>&1
  cd $BUILD/src
  log "opus done"
else
  log "opus cached"
fi

# ── 4.5 libwebp ──
# 图片转换为 webp 需要 libwebp 编码器；缺失时 ffmpeg 报
# "Error selecting an encoder / Encoder not found"。
# 关键：ffmpeg configure 对 libwebp 用 require_pkg_config（强制走 pkg-config），
# 不像 x264/x265 有裸库兜底探测。因此仅装 libwebp.a 不够，还必须保证
# $PREFIX/lib/pkgconfig/libwebp.pc 存在并可见（PKG_CONFIG_LIBDIR 指向该目录），
# 否则 configure 报 "libwebp >= 0.2.0 not found using pkg-config"。
# 缓存守卫：检查 .a、.pc 存在性，且 .pc 必须是"依赖已并入 Libs"的正确版本——
# 既不能是 CMake 原版（带 Requires.private），也不能是旧的只含 -lwebp 的版本
# （缺 -lsharpyuv 会在 ffmpeg 链接测试时失败）。任一不满足都强制重建自愈。
if [ ! -f $PREFIX/lib/libwebp.a ] || [ ! -f $PREFIX/lib/pkgconfig/libwebp.pc ] \
   || grep -q "Requires.private" "$PREFIX/lib/pkgconfig/libwebp.pc" 2>/dev/null \
   || ! grep -q "^Libs:.*-lsharpyuv" "$PREFIX/lib/pkgconfig/libwebp.pc" 2>/dev/null; then
  fetch libwebp.tar.gz "https://github.com/webmproject/libwebp/archive/refs/tags/v1.4.0.tar.gz"
  rm -rf libwebp && mkdir libwebp && tar xf libwebp.tar.gz -C libwebp --strip-components=1
  log "building libwebp"
  cmake -S libwebp -B libwebp/build -G "Unix Makefiles" \
      -DCMAKE_TOOLCHAIN_FILE=$NDK/build/cmake/android.toolchain.cmake \
      -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-${API} \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_INSTALL_PREFIX=$PREFIX -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
      -DBUILD_SHARED_LIBS=OFF \
      -DWEBP_BUILD_ANIM_UTILS=OFF -DWEBP_BUILD_CWEBP=OFF -DWEBP_BUILD_DWEBP=OFF \
      -DWEBP_BUILD_GIF2WEBP=OFF -DWEBP_BUILD_IMG2WEBP=OFF -DWEBP_BUILD_VWEBP=OFF \
      -DWEBP_BUILD_WEBPINFO=OFF -DWEBP_BUILD_WEBPMUX=OFF -DWEBP_BUILD_EXTRAS=OFF \
      > $BUILD/libwebp.log 2>&1
  cmake --build libwebp/build -j$JOBS >> $BUILD/libwebp.log 2>&1
  cmake --install libwebp/build >> $BUILD/libwebp.log 2>&1

  # 无条件覆盖 libwebp.pc。根因：ffmpeg require_pkg_config 强制走 pkg-config，
  # 且其 pkg_config_flags 默认为空（--enable-static 不会自动追加 --static），
  # 所以 check_func_headers 链接测试时 pkg-config --libs 只读 `Libs:`（忽略
  # Libs.private）。libwebp 的 WebPGetEncoderVersion 所在 webp_enc.o 会经
  # picture.o 间接引用 sharpyuv 库符号（SharpYuvConvert 等），若 -lsharpyuv 只在
  # Libs.private，链接时缺 sharpyuv → undefined reference → 检测失败，被笼统报成
  # "libwebp >= 0.2.0 not found using pkg-config"。故把 -lsharpyuv -lm 直接放进
  # Libs（无论 --static 与否都输出），并去掉 Requires.private 依赖。
  mkdir -p $PREFIX/lib/pkgconfig
  cat > $PREFIX/lib/pkgconfig/libwebp.pc <<EOF
prefix=$PREFIX
exec_prefix=\${prefix}
libdir=\${exec_prefix}/lib
includedir=\${prefix}/include

Name: libwebp
Description: Library for the WebP graphics format
Version: 1.4.0
Cflags: -I\${includedir}
Libs: -L\${libdir} -lwebp -lsharpyuv -lm
EOF
  # 同步补一份 libsharpyuv.pc 简版（无依赖），防止旧缓存里残留的
  # libwebp.pc 若仍被读取仍引用 sharpyuv 时因缺 .pc 而失败。
  cat > $PREFIX/lib/pkgconfig/libsharpyuv.pc <<EOF
prefix=$PREFIX
exec_prefix=\${prefix}
libdir=\${exec_prefix}/lib
includedir=\${prefix}/include/webp

Name: libsharpyuv
Description: Library for sharp RGB to YUV conversion
Version: 1.4.0
Cflags: -I\${includedir}
Libs: -L\${libdir} -lsharpyuv
Libs.private: -lm
EOF
  # libwebp_anim_encoder 对 libwebpmux 用 check_pkg_config（webp/mux.h +
  # WebPAnimEncoderOptionsInit）。mux 代码同样会经 picture/convert 路径间接引用
  # sharpyuv 与 math 符号；cmake 版 libwebpmux.pc 把依赖放 Requires/Libs.private，
  # 在非 --static 链接测试时同样缺符号导致 anim 编码器被静默禁用。重写之。
  cat > $PREFIX/lib/pkgconfig/libwebpmux.pc <<EOF
prefix=$PREFIX
exec_prefix=\${prefix}
libdir=\${exec_prefix}/lib
includedir=\${prefix}/include

Name: libwebpmux
Description: Library for animated WebP muxing
Version: 1.4.0
Cflags: -I\${includedir}
Libs: -L\${libdir} -lwebpmux -lwebp -lsharpyuv -lm
EOF
  log "libwebp.pc / libsharpyuv.pc / libwebpmux.pc written (deps in Libs)"
else
  log "libwebp cached"
fi

# ── 5. ffmpeg ──
# 缓存守卫：sysroot 安装产物缺失，或已 stage 的 dist 二进制缺失/无效（缺 PT_INTERP）
# 都强制重建。教训：此前守卫只看 $PREFIX/bin/ffmpeg，ldflags 变更（-static-pie →
# 动态 PIE）后旧静态产物被原样 stage、打包、安装，app 内 exec 直接 SIGSEGV(-11)。
FFMPEG_X264_STAMP="$PREFIX/bin/ffmpeg.ffmpegpp-x264-source"
_ffmpeg_dist_ok() {
  # FFmpeg links x264 statically; a rebuilt libx264.a does not update old binaries.
  [ -f "$FFMPEG_X264_STAMP" ] &&
    [ "$(cat "$FFMPEG_X264_STAMP" 2>/dev/null || true)" = "$X264_SOURCE_ID" ] || return 1
  [ -f $BUILD/dist/libffmpeg.so ] && [ -f $BUILD/dist/libffprobe.so ] || return 1
  for _b in $BUILD/dist/libffmpeg.so $BUILD/dist/libffprobe.so; do
    $TOOLCHAIN/bin/llvm-readelf -lW "$_b" 2>/dev/null \
        | grep -q 'Requesting program interpreter: /system/bin/linker64' || return 1
    # libc++_shared.so 是 NDK 私有库，设备不存在；configure 在检测到 C++ 依赖
    # 时会自动追加 -lc++，会拉入 NEEDED libc++_shared.so。缓存命中命中到旧
    # 产物时这里返回 1，强制走 then 分支重新构建。
    $TOOLCHAIN/bin/llvm-readelf -d "$_b" 2>/dev/null \
        | grep -q 'libc++_shared\.so' && return 1
    # 新增 MediaCodec 硬编守卫：旧缓存虽然可能含 libwebp，但没有
    # h264_mediacodec；必须判无效并强制重跑 configure/make。
    #
    # 注意：字符串探测必须用 `grep -aq` 直接搜二进制，绝不能用
    # `llvm-strings | grep -q`！脚本开了 `set -o pipefail`，而 grep -q
    # 匹配到第一处就退出 → 上游 llvm-strings 收到 SIGPIPE → 管道整体
    # 返回 141 —— 即使字符串存在也判否。这个坑曾让缓存守卫永远判无效
    # （ffmpeg 每次都重建）、让最终验收误报「编码器缺失」。
    if [[ "$_b" == *libffmpeg.so ]]; then
      grep -aq 'h264_mediacodec' "$_b" || return 1
    fi
    # ffmpeg/ffprobe 二进制内嵌 encoder 名 "libwebp"，直接搜二进制判定。
    grep -aq 'libwebp' "$_b" || return 1
  done
  return 0
}
if [ ! -f $PREFIX/bin/ffmpeg ] || ! _ffmpeg_dist_ok; then
  fetch ffmpeg.tar.gz "https://github.com/FFmpeg/FFmpeg/archive/refs/tags/n8.0.tar.gz"
  rm -rf ffmpeg && mkdir ffmpeg && tar xf ffmpeg.tar.gz -C ffmpeg --strip-components=1
  cd ffmpeg
  log "configuring ffmpeg"
  # --host-cc 用系统 /usr/bin/gcc：PATH 里的 /mnt/devtools/usr/bin/gcc 缺少 cc1
  # pkg-config：libs 装在 sysroot 内，PCFILES 用 sysroot 前缀解析
  export PKG_CONFIG=/usr/bin/pkg-config
  export PKG_CONFIG_LIBDIR=$PREFIX/lib/pkgconfig
  export PKG_CONFIG_SYSROOT_DIR=
  # ── 缓存产物预检：binwrap 报 "cached" 不代表库真的躺在 PREFIX 里 ──
  # 直接把 lame.pc 的 Version/Cflags/Libs 打到控制台，configure 一旦报
  # "libmp3lame >= 3.98.3 not found"，无需翻 config.log 就能对出根因
  # （pc 缺失 / include 布局不对 / 静态库没装）。
  if [ -e "$PREFIX/lib/pkgconfig/libmp3lame.pc" ]; then
    log "lame.pc: $(grep -E '^(Version|Cflags|Libs)' "$PREFIX/lib/pkgconfig/libmp3lame.pc" | tr '\n' '|')"
  else
    log "PRECHECK MISS: no libmp3lame.pc under $PKG_CONFIG_LIBDIR"
    log "pkgconfig dir content: $(ls "$PREFIX/lib/pkgconfig" 2>/dev/null | tr '\n' ' ')"
  fi
  [ -e "$PREFIX/lib/libmp3lame.a" ] && log "precheck: libmp3lame.a OK" || log "PRECHECK MISS: libmp3lame.a"
  [ -e "$PREFIX/include/libmp3lame/lame.h" ] && log "precheck: include/libmp3lame/lame.h OK" \
      || log "include dirs: $(ls "$PREFIX/include" 2>/dev/null | tr '\n' ' ')"

  # ── Android 硬件编解码（MediaCodec，修复：移动端处理视频无 GPU 加速）──
  # --enable-mediacodec 启用 NDK MediaCodec 包装层：自带解码器
  #   h264/vp8/vp9/av1_mediacodec 与编码器 h264/h265_mediacodec，buffer
  #   模式无需 JVM —— 与子进程执行方式兼容。
  # --enable-jni 提供 MediaCodec 所需 JNI 工具函数；configure 自动链接
  #   -lmediandk/-landroid。旧 APK 的内置 ffmpeg 无这些编码器时，后端
  #   resolveEncoder 明确报「不支持的编码器」，重跑本脚本再打 APK 即可。
  #
  # 注意：参数全部放进数组再展开执行。此前的错误写法把注释行插在反斜杠
  # 续行体内 —— bash 遇到续行后接的空白+# 注释会在该物理行的真实换行符处
  # 截断整条命令，--extra-cflags/--extra-ldflags 全部丢失，lame/webp 探测
  # 失败；数组写法从根上消除这类续行/注释交互问题，且诊断时可精确回放 argv。
  CONFIGURE_ARGS=(
      --target-os=android --arch=aarch64 --cpu=armv8-a
      --enable-cross-compile --cross-prefix=aarch64-linux-android-
      --host-cc=/usr/bin/gcc
      --pkg-config=/usr/bin/pkg-config
      --cc=$CC --cxx=$CXX --sysroot=$SYSROOT
      --ar=$TOOLCHAIN/bin/llvm-ar --nm=$TOOLCHAIN/bin/llvm-nm
      --ranlib=$TOOLCHAIN/bin/llvm-ranlib --strip=$TOOLCHAIN/bin/llvm-strip
      --prefix=$PREFIX
      --enable-static --disable-shared --enable-pic
      --disable-doc --disable-debug --disable-network --disable-ffplay
      --enable-ffmpeg --enable-ffprobe --enable-small
      --enable-gpl --enable-libx264 --enable-libx265
      --enable-libmp3lame --enable-libopus --enable-libwebp
      --enable-mediacodec --enable-jni
      "--extra-cflags=-I$PREFIX/include $CFLAGS_COMMON"
      "--extra-ldflags=-L$PREFIX/lib -lm -Wl,--dynamic-linker=/system/bin/linker64 -Wl,--exclude-libs=ALL"
      "--extra-libs=-l:libc++.a -l:libunwind.a -ldl -lm"
  )
  log "configure argv (${#CONFIGURE_ARGS[@]} args): ${CONFIGURE_ARGS[*]}"
  ./configure "${CONFIGURE_ARGS[@]}" \
      > $BUILD/ffmpeg_config.log 2>&1 || { \
        echo "===== ffmpeg configure 失败诊断 ====="; \
        echo "--- config.log 中 libwebp / webp/encode / check_func_headers 相关 ---"; \
        grep -n -E "libwebp|webp/encode|WebPGetEncoder|check_func_headers|test_pkg_config|test_ld" $BUILD/ffmpeg_config.log | tail -40; \
        echo "--- config.log 末 60 行 ---"; \
        tail -60 $BUILD/ffmpeg_config.log; \
        echo "--- 真正的 ffbuild/config.log 中 libwebp / pkg-config 相关 ---"; \
        grep -n -E "libwebp|webp/encode|WebPGetEncoder|test_pkg_config|check_func_headers|test_ld|Package|not found|cannot find|error:" $BUILD/src/ffmpeg/ffbuild/config.log 2>&1 | tail -60; \
        echo "--- ffbuild/config.log 末 40 行 ---"; \
        tail -40 $BUILD/src/ffmpeg/ffbuild/config.log 2>&1; \
        echo "--- pkg-config 环境 ---"; \
        echo "PKG_CONFIG='$PKG_CONFIG'"; \
        echo "PKG_CONFIG_LIBDIR='$PKG_CONFIG_LIBDIR'"; \
        echo "PKG_CONFIG_SYSROOT_DIR='$PKG_CONFIG_SYSROOT_DIR'"; \
        echo "--- \$PREFIX/lib 实际内容 ---"; \
        ls -la $PREFIX/lib/ 2>&1 | head -40; \
        echo "--- \$PREFIX/include/webp 实际内容 ---"; \
        ls -la $PREFIX/include/webp/ 2>&1 | head -20; \
        echo "--- 全盘查找 libwebp/sharpyuv 产物（防装到意外位置）---"; \
        find $PREFIX -maxdepth 5 \( -name 'libwebp*' -o -name 'libsharpyuv*' -o -name 'encode.h' \) 2>/dev/null | head -40; \
        echo "--- 手动 pkg-config 检查 ---"; \
        $PKG_CONFIG --exists --print-errors "libwebp >= 0.2.0" 2>&1 && echo "[pkg-config exists] OK" || echo "[pkg-config exists] FAIL"; \
        echo "cflags: $($PKG_CONFIG --cflags --static libwebp 2>&1)"; \
        echo "libs:   $($PKG_CONFIG --libs --static libwebp 2>&1)"; \
        exit 1; }
  # ── 配置结果硬校验（fail fast，避免白跑几分钟 make）──
  # mediacodec 是显式请求的外部库：依赖（android/mediandk/pthreads）不满足时
  # configure 会 die，能走到这里说明依赖通过。但仍直接核对生成的头文件，把
  # 「编码器没编进去」的失败拦在 make 之前。
  #
  # 注意：宏所在文件分两层。CONFIG_MEDIACODEC / CONFIG_JNI 这类全局宏在
  # config.h；而 CONFIG_H264_MEDIACODEC_ENCODER 这类按编解码器粒度的宏
  # 自 FFmpeg n5.0 起全部在 config_components.h —— 只 grep config.h 会把
  # configure 成功的构建误判为「编码器未启用」直接 exit 1（CI 白跑）。
  _FFMPEG_CONFIG_H=$BUILD/src/ffmpeg/config.h
  _FFMPEG_CONFIG_COMPONENTS_H=$BUILD/src/ffmpeg/config_components.h
  _dump_mediacodec_diag() {
    echo "--- config.h 中 mediacodec 相关标志 ---" >&2
    grep -E 'CONFIG_(MEDIACODEC|JNI)' "$_FFMPEG_CONFIG_H" 2>/dev/null || echo "(无匹配行)" >&2
    echo "--- config_components.h 中 mediacodec 编解码器标志 ---" >&2
    grep -E 'CONFIG_(H264|HEVC|VP8|VP9|AV1|MP3|MPEG2|MPEG4)_MEDIACODEC_(DECODER|ENCODER)' \
        "$_FFMPEG_CONFIG_COMPONENTS_H" 2>/dev/null || echo "(无匹配行)" >&2
    echo "--- ffbuild/config.log 中 mediacodec/jni/mediandk 检测记录（末 40 行）---" >&2
    grep -iE 'mediacodec|mediandk|jni' "$BUILD/src/ffmpeg/ffbuild/config.log" 2>/dev/null | tail -40 || echo "(无匹配行)" >&2
  }
  if ! grep -q 'define CONFIG_MEDIACODEC 1' "$_FFMPEG_CONFIG_H" 2>/dev/null; then
    echo "ERROR: configure 完成，但 CONFIG_MEDIACODEC 未启用（mediacodec 依赖检测失败）" >&2
    _dump_mediacodec_diag
    exit 1
  fi
  _check_enc_macro() {
    # 编解码器粒度宏：新版在 config_components.h，旧版(n5.0 前)在 config.h
    { grep -q "define $1 1" "$_FFMPEG_CONFIG_COMPONENTS_H" 2>/dev/null \
       || grep -q "define $1 1" "$_FFMPEG_CONFIG_H" 2>/dev/null; }
  }
  for _enc in CONFIG_H264_MEDIACODEC_ENCODER CONFIG_HEVC_MEDIACODEC_ENCODER; do
    if ! _check_enc_macro "$_enc"; then
      echo "ERROR: $_enc 未启用（mediacodec 硬编编码器不会编入）" >&2
      _dump_mediacodec_diag
      exit 1
    fi
  done
  log "config 校验通过：mediacodec + h264/hevc_mediacodec encoder 已启用"
  log "building ffmpeg"
  make -j$JOBS > $BUILD/ffmpeg_make.log 2>&1 || { tail -40 $BUILD/ffmpeg_make.log; exit 1; }
  make install >> $BUILD/ffmpeg_make.log 2>&1
  printf '%s\n' "$X264_SOURCE_ID" > "$FFMPEG_X264_STAMP"
  log "ffmpeg done"
else
  log "ffmpeg cached"
fi

# ── 6. 拷贝 ffmpeg/ffprobe 为 dist 产物。
#    动态 PIE（ET_DYN，带 PT_INTERP → /system/bin/linker64）二进制会被 Android
#    安装器解压到 nativeLibraryDir（可执行上下文），再由 build_apk.sh 转存到
#    jniLibs，Android 侧直接 exec nativeLibraryDir/libffmpeg.so 与 libffprobe.so。──
cp -f $PREFIX/bin/ffmpeg  $BUILD/dist/libffmpeg.so
cp -f $PREFIX/bin/ffprobe $BUILD/dist/libffprobe.so

# ── 6.5 验收：stage 产物必须带 PT_INTERP（→ /system/bin/linker64）。
#     Android 只允许 exec 带 INTERP 的 ELF；缺 INTERP 的静态 PIE 一启动就
#     SIGSEGV(-11)。这里硬失败，杜绝坏产物流入 jniLibs / APK。──
for _b in $BUILD/dist/libffmpeg.so $BUILD/dist/libffprobe.so; do
  if ! $TOOLCHAIN/bin/llvm-readelf -lW "$_b" | grep -q 'Requesting program interpreter: /system/bin/linker64'; then
    echo "ERROR: $_b 缺少 PT_INTERP(/system/bin/linker64)，Android 上无法 exec" >&2
    echo "       请检查 configure 的 --extra-ldflags 是否保留了动态链接（勿加 -static/-static-pie）" >&2
    exit 1
  fi
  # 只允许依赖系统公共库（libc/libm/libdl）；libc++_shared.so 是 NDK 私有库，
  # 设备上不存在 —— 若 configure 自动附加了 -lc++（C 驱动检测到 libx265 C++
  # 依赖时会追加），在这里硬失败而不是装进 APK。
  #   extra-libs 已经用 -l:libc++.a -l:libunwind.a 显式链静态归档，
  #   --extra-ldflags 加 -Wl,--exclude-libs=ALL 防止外部 libc++.so 溜进 NEEDED；
  #   如果还是依赖 libc++_shared，说明你的 configure 检测逻辑有差异，请
  #   把 build_ffmpeg.sh 的 extra-libs 改为 ${NDK}/.../libc++_static.a 全路径。
  if $TOOLCHAIN/bin/llvm-readelf -d "$_b" | grep -q 'libc++_shared\.so'; then
    echo "ERROR: $_b 依赖 libc++_shared.so（系统不存在）" >&2
    echo "       1) 清掉 CI 缓存（dist 里的旧二进制）；" >&2
    echo "       2) 确认 NDK 的 sysroot 里有 sysroot/usr/lib/<triple>/<API>/libc++.a；" >&2
    echo "       3) 必要时改 --extra-libs 为绝对路径的 libc++_static.a。" >&2
    exit 1
  fi
done
# 硬校验：ffmpeg 产物必须真的编译进了 MediaCodec 硬编编码器。
# 教训：缓存命中 / configure 静默失败都可能产出「看起来正常但没有
# h264_mediacodec」的 ffmpeg，一旦打包进 APK，移动端 GPU 编码会无声
# 回退到 CPU（用户在手机上看到 CPU 占满、速度极慢）。
# 必须用 `grep -aq` 直接搜二进制：`llvm-strings | grep -q` 在 pipefail
# 下会因 SIGPIPE 把「匹配成功」误判为失败（教训详见 _ffmpeg_dist_ok）。
if ! grep -aq 'h264_mediacodec' "$BUILD/dist/libffmpeg.so"; then
  echo "ERROR: libffmpeg.so 未包含 h264_mediacodec 编码器" >&2
  echo "--- config.h / config_components.h 中 mediacodec 相关标志 ---" >&2
  grep -E 'CONFIG_(MEDIACODEC|JNI)' "$BUILD/src/ffmpeg/config.h" 2>/dev/null || echo "(config.h 无匹配行)" >&2
  # 按编解码器粒度的宏自 FFmpeg n5.0 起在 config_components.h（不在 config.h）
  grep -E 'CONFIG_(H264|HEVC|VP8|VP9|AV1|MP3|MPEG2|MPEG4)_MEDIACODEC_(DECODER|ENCODER)' \
      "$BUILD/src/ffmpeg/config_components.h" 2>/dev/null || echo "(config_components.h 无匹配行)" >&2
  echo "--- ffbuild/config.log 中 mediacodec/jni/mediandk 检测记录（末 40 行）---" >&2
  grep -iE 'mediacodec|mediandk|jni' "$BUILD/src/ffmpeg/ffbuild/config.log" 2>/dev/null | tail -40 || echo "(无匹配行)" >&2
  echo "       若以上显示 mediacodec 已启用但二进制仍缺编码器，请清掉" >&2
  echo "       FFMPEGPP_CACHE 强制完整重建，并核对 make 日志 ffmpeg_make.log。" >&2
  exit 1
fi
log "ffmpeg/ffprobe staged (PT_INTERP ok): $(ls -la $BUILD/dist)"

# ── 7. libffmpegpp.so (C++ 后端) ──
# 用源码 hash 标记判断是否需要重建：即使 restore-keys 恢复了旧缓存，
# 只要 server_cpp 源码变了（hash 不匹配）就会强制重新编译，避免产物过时。
SRC_HASH=$(find "$FFMPEGPP_ROOT/server_cpp/src" "$FFMPEGPP_ROOT/server_cpp/include" \
    "$FFMPEGPP_ROOT/server_cpp/runtime" "$FFMPEGPP_ROOT/server_cpp/CMakeLists.txt" \
    "$FFMPEGPP_ROOT/build/android/build_ffmpeg.sh" -type f 2>/dev/null | sort | xargs md5sum 2>/dev/null | md5sum | cut -d' ' -f1)
[ -z "$SRC_HASH" ] && SRC_HASH="nosrc"
CACHED_HASH=""
[ -f $BUILD/dist/libffmpegpp.so.hash ] && CACHED_HASH=$(cat $BUILD/dist/libffmpegpp.so.hash)
if [ -f $BUILD/dist/libffmpegpp.so ] && [ "$CACHED_HASH" = "$SRC_HASH" ]; then
  log "libffmpegpp.so cached (src hash match)"
else
  log "building libffmpegpp.so (src hash: $SRC_HASH)"
  rm -rf $BUILD/server_cpp_build && mkdir -p $BUILD/server_cpp_build
  cmake -S "$FFMPEGPP_ROOT/server_cpp" \
      -B $BUILD/server_cpp_build \
      -DCMAKE_TOOLCHAIN_FILE=$NDK/build/cmake/android.toolchain.cmake \
      -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-${API} \
      -DCMAKE_BUILD_TYPE=Release \
      -DFFMPEGPP_ENABLE_PLUGINS=ON -DANDROID_STL=c++_static \
      > $BUILD/server_cpp_cmake.log 2>&1 || { tail -30 $BUILD/server_cpp_cmake.log; exit 1; }
  cmake --build $BUILD/server_cpp_build -j$JOBS > $BUILD/server_cpp_make.log 2>&1 \
      || { tail -30 $BUILD/server_cpp_make.log; exit 1; }
  cp -f $BUILD/server_cpp_build/libffmpegpp.so $BUILD/dist/libffmpegpp.so
  echo "$SRC_HASH" > $BUILD/dist/libffmpegpp.so.hash
  log "libffmpegpp.so staged"
fi
ls -la $BUILD/dist
log "ALL DONE"
