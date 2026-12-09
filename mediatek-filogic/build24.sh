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

# ======== 集成第三方游戏加速器插件 ipk ========
echo "🔄 下载雷神加速器管理插件 ipk"
wget -q https://github.com/Arlen-Du/luci-app-leigod-manager/releases/download/v1.0.1/luci-app-leigod-manager_1.0.1_all.ipk -P /home/build/immortalwrt/packages/
echo "🔄 下载 UU 游戏加速器插件 ipk"
wget -q https://github.com/xiaodoudou/luci-app-uugamebooster/releases/download/v2.6/luci-app-uugamebooster_2.6-1_all.ipk -P /home/build/immortalwrt/packages/
echo "🔄 下载 XboxDownload 加速插件 ipk"
wget -q https://github.com/Zachery-Liu/luci-app-xboxdownload-openwrt/releases/download/v1.3.5/luci-app-xboxdownload-openwrt_1.3.5-r0_all.ipk -P /home/build/immortalwrt/packages/
ls -lh /home/build/immortalwrt/packages/*leigod* /home/build/immortalwrt/packages/*uugame* /home/build/immortalwrt/packages/*xboxdownload* 2>/dev/null

# ======== 补丁：雷神面板「安装核心」强制走 nftables 后端 ========
# 原因：固件含 iptables 命令（openclash 依赖带入），雷神安装脚本会误判为 iptables 后端，
#       进而强装官方源里不存在的 iptables-mod-tproxy 而失败。注入环境变量强制走 nftables。
echo "🔧 给雷神 rpcd 注入 FIREWALL_BACKEND=nftables..."
LEIGOD_IPK=$(ls /home/build/immortalwrt/packages/*leigod*manager*.ipk 2>/dev/null | head -1)
if [ -n "${LEIGOD_IPK}" ] && [ -f "${LEIGOD_IPK}" ]; then
    PATCH_DIR=/tmp/leigod_patch
    rm -rf "${PATCH_DIR}" && mkdir -p "${PATCH_DIR}/data"
    gzip -dc "${LEIGOD_IPK}" | tar -x -C "${PATCH_DIR}" 2>/dev/null && \
    gzip -dc "${PATCH_DIR}/data.tar.gz" | tar -x -C "${PATCH_DIR}/data" 2>/dev/null && \
    [ -f "${PATCH_DIR}/data/usr/libexec/rpcd/leigod" ] && {
        if ! grep -q 'FIREWALL_BACKEND=nftables' "${PATCH_DIR}/data/usr/libexec/rpcd/leigod"; then
            sed -i '1a FIREWALL_BACKEND=nftables; export FIREWALL_BACKEND' "${PATCH_DIR}/data/usr/libexec/rpcd/leigod"
        fi
        # 把面板依赖清单里不存在的 iptables-mod-tproxy 换成已装的 kmod-ipt-tproxy
        # （只改清单字符串，不动 case 分支；官方源无 iptables-mod-tproxy，面板点安装必失败）
        sed -i 's/iptables iptables-mod-tproxy kmod-ipt-tproxy/iptables kmod-ipt-tproxy/g' "${PATCH_DIR}/data/usr/libexec/rpcd/leigod"
        sed -i 's/iptables iptables-mod-tproxy kmod/iptables kmod/g' "${PATCH_DIR}/data/usr/libexec/rpcd/leigod"
        (cd "${PATCH_DIR}/data" && tar -czf ../data.tar.gz .)
        (cd "${PATCH_DIR}" && tar -czf "${LEIGOD_IPK}" ./debian-binary ./control.tar.gz ./data.tar.gz)
        echo "✅ 雷神 rpcd 补丁完成：面板安装将自动走 nftables 后端"
    } || echo "⚠️ 雷神补丁失败，将使用原版 ipk（面板安装需手动带 FIREWALL_BACKEND=nftables）"
    rm -rf "${PATCH_DIR}"
else
    echo "⚠️ 未找到雷神 ipk，跳过补丁"
fi

# ======== 固化正确的 ImmortalWrt 软件源（免刷机后手动改源）========
mkdir -p /home/build/immortalwrt/files/etc/opkg
cat > /home/build/immortalwrt/files/etc/opkg/distfeeds.conf <<'EOF'
src/gz immortalwrt_core https://mirrors.ustc.edu.cn/immortalwrt/releases/24.10.6/targets/mediatek/filogic/kmods/6.6.133-1-a8b93917f464536104594f27d870028d
src/gz immortalwrt_base https://mirrors.ustc.edu.cn/immortalwrt/releases/24.10.6/packages/aarch64_cortex-a53/base
src/gz immortalwrt_luci https://mirrors.ustc.edu.cn/immortalwrt/releases/24.10.6/packages/aarch64_cortex-a53/luci
src/gz immortalwrt_packages https://mirrors.ustc.edu.cn/immortalwrt/releases/24.10.6/packages/aarch64_cortex-a53/packages
src/gz immortalwrt_routing https://mirrors.ustc.edu.cn/immortalwrt/releases/24.10.6/packages/aarch64_cortex-a53/routing
src/gz immortalwrt_telephony https://mirrors.ustc.edu.cn/immortalwrt/releases/24.10.6/packages/aarch64_cortex-a53/telephony
EOF
echo "✅ 已固化 ImmortalWrt 软件源"

# ======== 固化雷神加速核心（刷机后直接显示已安装，无需点安装）========
echo "🔄 下载雷神加速核心 bundle（arm64，约4.7MB）"
mkdir -p /home/build/immortalwrt/files/usr/sbin/leigod
CORE_BUNDLE=/tmp/acc-bundle-arm64.tar.gz
wget -q "http://119.3.40.126/router_plugin_new/acc-bundle-arm64.tar.gz" -O "${CORE_BUNDLE}" || \
wget -q "https://119.3.40.126/router_plugin_new/acc-bundle-arm64.tar.gz" -O "${CORE_BUNDLE}"
if [ -s "${CORE_BUNDLE}" ]; then
    tar -xzf "${CORE_BUNDLE}" -C /home/build/immortalwrt/files/usr/sbin/leigod/
    chmod +x /home/build/immortalwrt/files/usr/sbin/leigod/* 2>/dev/null
    # xdb 需放到 config_dir(/etc/config)
    mkdir -p /home/build/immortalwrt/files/etc/config
    mv -f /home/build/immortalwrt/files/usr/sbin/leigod/ipdatacloud_country.xdb \
          /home/build/immortalwrt/files/etc/config/ipdatacloud_country.xdb 2>/dev/null
    # 卸载脚本改名（web 接口固定调用此名）
    [ -f /home/build/immortalwrt/files/usr/sbin/leigod/uninstall-runtime.sh ] && \
      mv -f /home/build/immortalwrt/files/usr/sbin/leigod/uninstall-runtime.sh \
            /home/build/immortalwrt/files/usr/sbin/leigod/leigod_uninstall.sh
    echo "✅ 雷神核心文件已预置"

    # 首次启动脚本：生成配置 + 部署 init + 启动服务
    mkdir -p /home/build/immortalwrt/files/etc/uci-defaults
    cat > /home/build/immortalwrt/files/etc/uci-defaults/98-leigod-core <<'LEIGODEOF'
#!/bin/sh
# 雷神核心预装的首次启动初始化（nftables + tproxy，已实测可用）
SBIN=/usr/sbin/leigod
CFG=/etc/config
[ -x "${SBIN}/acc-gw.router.arm64" ] || exit 0

# 1. 生成 accelerator.ini
cat > "${CFG}/accelerator.ini" <<EOF2
[base]
url="https://opapi.xxghh.biz/speed/router/plug/check"
channel="2"
appid="nnMobile_d0k3duup"
heart="https://opapi.xxghh.biz/speed/router/heartbeat"
base_url="https://opapi.xxghh.biz/speed"
env_mode=release

[update]
domain="https://opapi.xxghh.biz/nn-version/version/plug/upgrade"
EOF2

# 2. 生成 acc_firewall.ini（nftables 后端 + tproxy 模式）
cat > "${CFG}/acc_firewall.ini" <<EOF2
[firewall]
backend=nftables
mode=tproxy
tproxy_ip=0.0.0.0
EOF2

# 3. 生成 acc_version.ini（从二进制读取真实版本）
ver=$("${SBIN}/acc-gw.router.arm64" -v 2>/dev/null | awk '{print $NF}' | head -n1)
[ -z "$ver" ] && ver="1.2.1.40"
cat > "${CFG}/acc_version.ini" <<EOF2
[version]
version=${ver}
EOF2

# 4. 部署 init 脚本并开机自启
if [ -f "${SBIN}/acc.init" ]; then
    cp -f "${SBIN}/acc.init" /etc/init.d/acc
    chmod +x /etc/init.d/acc
    /etc/init.d/acc enable >/dev/null 2>&1
fi

# 5. 加载内核模块并启动
modprobe nft_tproxy 2>/dev/null
modprobe tun 2>/dev/null
/etc/init.d/acc start >/dev/null 2>&1
exit 0
LEIGODEOF
    chmod +x /home/build/immortalwrt/files/etc/uci-defaults/98-leigod-core
    echo "✅ 雷神核心首次启动脚本已写入"
else
    echo "⚠️ 雷神核心 bundle 下载失败，核心将保持不预装（可面板点安装）"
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
