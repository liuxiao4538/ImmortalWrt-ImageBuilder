#!/bin/bash
source shell/custom-packages.sh
source shell/switch_repository.sh
# 该文件实际为imagebuilder容器内的build.sh

#echo "✅ 你选择了第三方软件包：$CUSTOM_PACKAGES"
# 下载 run 文件仓库
echo "🔄 正在同步第三方软件仓库 Cloning run file repo..."
git clone --depth=1 https://github.com/wukongdaily/store.git /tmp/store-run-repo

# 拷贝 run/arm64 下所有 run 文件和ipk文件 到 extra-packages 目录
mkdir -p /home/build/immortalwrt/extra-packages
cp -r /tmp/store-run-repo/run/arm64/* /home/build/immortalwrt/extra-packages/

echo "✅ Run files copied to extra-packages:"
ls -lh /home/build/immortalwrt/extra-packages/*.run
# 解压并拷贝ipk到packages目录
sh shell/prepare-packages.sh

# ===== 内置三个第三方游戏插件（ImmortalWrt 官方源不包含）=====
# 插件均使用作者 Release 的 all 架构 ipk，下载后放入 ImageBuilder 本地 packages/
# 雷神加速器 1.0.1 / UU 加速器 2.6-1 / Xbox 下载助手 1.3.5-r0
echo "🔄 正在准备内置第三方游戏插件 ipk..."
mkdir -p /home/build/immortalwrt/packages
fetch_plugin_ipk() {
    ipk_name="$1"
    ipk_url="$2"
    ipk_sha="$3"
    dst="/home/build/immortalwrt/packages/$ipk_name"
    if [ -f "$dst" ]; then
        echo "⏭️  已存在，跳过: $ipk_name"
        return 0
    fi
    for mirror in "" "https://gh-proxy.com/" "https://ghfast.top/"; do
        echo "⬇️  下载 $ipk_name <- ${mirror}${ipk_url}"
        curl -fsSL --retry 2 --max-time 180 -o "${dst}.tmp" "${mirror}${ipk_url}" || continue
        actual_sha=$(sha256sum "${dst}.tmp" | cut -d' ' -f1)
        if [ "$actual_sha" = "$ipk_sha" ]; then
            mv "${dst}.tmp" "$dst"
            echo "✅ 校验通过: $ipk_name"
            return 0
        fi
        echo "⚠️  SHA256 不匹配: $ipk_name (期望 $ipk_sha, 实际 $actual_sha)"
        rm -f "${dst}.tmp"
    done
    echo "❌ 无法获取插件 ipk: $ipk_name" >&2
    return 1
}

# 雷神加速器：LuCI 菜单 服务 -> 雷神加速器
fetch_plugin_ipk "luci-app-leigod-manager_1.0.1_all.ipk" \
  "https://github.com/Arlen-Du/luci-app-leigod-manager/releases/download/v1.0.1/luci-app-leigod-manager_1.0.1_all.ipk" \
  "9321c2f3023dfdc6149bc88b64cf5218fe76706c945ef093dbdae6201eedc606" || exit 1
# UU 加速器：LuCI 菜单 服务 -> UU Game Booster（all 架构，ARM 原生运行）
fetch_plugin_ipk "luci-app-uugamebooster_2.6-1_all.ipk" \
  "https://github.com/xiaodoudou/luci-app-uugamebooster/releases/download/v2.6/luci-app-uugamebooster_2.6-1_all.ipk" \
  "1afecc6006482e960813949d6012975200ce5c64d352c762238ef0cf73361a3c" || exit 1
# Xbox 下载助手：LuCI 菜单 服务 -> Xbox 下载助手
fetch_plugin_ipk "luci-app-xboxdownload-openwrt_1.3.5-r0_all.ipk" \
  "https://github.com/Zachery-Liu/luci-app-xboxdownload-openwrt/releases/download/v1.3.5/luci-app-xboxdownload-openwrt_1.3.5-r0_all.ipk" \
  "4fb907d8aa90da916873255f88f71fd4520bcbf937b5153ca8af933f6805388a" || exit 1

ls -lah /home/build/immortalwrt/packages/
# 添加架构优先级信息
sed -i '1i\
arch aarch64_generic 10\n\
arch aarch64_cortex-a53 15' repositories.conf



# yml 传入的路由器型号 PROFILE
echo "Building for profile: $PROFILE"

echo "Include Docker: $INCLUDE_DOCKER"
echo "Create pppoe-settings"
mkdir -p  /home/build/immortalwrt/files/etc/config

# 创建pppoe配置文件 yml传入pppoe变量————>pppoe-settings文件
cat << EOF > /home/build/immortalwrt/files/etc/config/pppoe-settings
enable_pppoe=${ENABLE_PPPOE}
pppoe_account=${PPPOE_ACCOUNT}
pppoe_password=${PPPOE_PASSWORD}
EOF

echo "cat pppoe-settings"
cat /home/build/immortalwrt/files/etc/config/pppoe-settings

# 输出调试信息
echo "$(date '+%Y-%m-%d %H:%M:%S') - Starting build process..."


# 定义所需安装的包列表 下列插件你都可以自行删减
PACKAGES=""
PACKAGES="$PACKAGES curl luci luci-i18n-base-zh-cn"
PACKAGES="$PACKAGES luci-i18n-firewall-zh-cn"
PACKAGES="$PACKAGES luci-theme-argon"
PACKAGES="$PACKAGES luci-app-argon-config"
PACKAGES="$PACKAGES luci-i18n-argon-config-zh-cn"
PACKAGES="$PACKAGES luci-i18n-diskman-zh-cn"
#24.10.0
PACKAGES="$PACKAGES luci-i18n-package-manager-zh-cn"
PACKAGES="$PACKAGES luci-i18n-ttyd-zh-cn"
PACKAGES="$PACKAGES openssh-sftp-server"
# 文件管理器
PACKAGES="$PACKAGES luci-i18n-filemanager-zh-cn"


# 第三方软件包 合并
# ======== shell/custom-packages.sh =======
if [ "$PROFILE" = "glinet_gl-axt1800" ] || [ "$PROFILE" = "glinet_gl-ax1800" ]; then
    # 这2款 暂时不支持第三方插件的集成 snapshot版本太高 opkg换成apk包管理器 6.12内核 
    echo "Model:$PROFILE not support third-parted packages"
    PACKAGES="$PACKAGES -luci-i18n-diskman-zh-cn luci-i18n-homeproxy-zh-cn"
else
    echo "Other Model:$PROFILE"
    PACKAGES="$PACKAGES $CUSTOM_PACKAGES"
fi

# 判断是否需要编译 Docker 插件
if [ "$INCLUDE_DOCKER" = "yes" ]; then
    PACKAGES="$PACKAGES luci-i18n-dockerman-zh-cn"
    echo "Adding package: luci-i18n-dockerman-zh-cn"
fi

# 若构建openclash 则添加内核
if echo "$PACKAGES" | grep -q "luci-app-openclash"; then
    echo "✅ 已选择 luci-app-openclash，添加 openclash core"
    mkdir -p files/etc/openclash/core
    # Download clash_meta
    META_URL="https://raw.githubusercontent.com/vernesong/OpenClash/core/master/meta/clash-linux-arm64.tar.gz"
    wget -qO- $META_URL | tar xOvz > files/etc/openclash/core/clash_meta
    chmod +x files/etc/openclash/core/clash_meta
    # Download GeoIP and GeoSite
    wget -q https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat -O files/etc/openclash/GeoIP.dat
    wget -q https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat -O files/etc/openclash/GeoSite.dat
    # Download latest openclash Client
    URL=$(curl -s https://api.github.com/repos/vernesong/OpenClash/releases/latest \
      | grep "browser_download_url.*ipk" \
      | head -n1 \
      | cut -d '"' -f 4)
    echo "OpenClash latest ipk: $URL"
    wget "$URL" -P /home/build/immortalwrt/packages/
else
    echo "⚪️ 未选择 luci-app-openclash"
fi


# 构建镜像
echo "$(date '+%Y-%m-%d %H:%M:%S') - Building image with the following packages:"
echo "$PACKAGES"

make image PROFILE=$PROFILE PACKAGES="$PACKAGES" FILES="/home/build/immortalwrt/files"

if [ $? -ne 0 ]; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') - Error: Build failed!"
    exit 1
fi

echo "$(date '+%Y-%m-%d %H:%M:%S') - Build completed successfully."
