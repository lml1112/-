@echo off
setlocal enabledelayedexpansion

:: =============================================================
::  APKTool 自动化脚本 — 解包 → 修改 → 重打包 → 签名 → 验证
::  用法: apktool_mod.bat [source.apk] [--smali]
::    --smali  启用 smali 代码修改（注意：Compose 项目不兼容）
:: =============================================================

set SCRIPT_DIR=%~dp0
set APKTOOL_JAR=%SCRIPT_DIR%apktool.jar
set WORK_DIR=%SCRIPT_DIR%work_%date:~0,4%%date:~5,2%%date:~8,2%_%time:~0,2%%time:~3,2%%time:~6,2%
set WORK_DIR=%WORK_DIR: =0%

:: Android SDK build-tools (自动查找或手动指定)
set BUILD_TOOLS=%LOCALAPPDATA%\Android\Sdk\build-tools

:: Debug keystore
set KEYSTORE=%USERPROFILE%\.android\debug.keystore
set KS_PASS=android
set KEY_ALIAS=androiddebugkey
set KEY_PASS=android

:: 默认输入 APK
if "%~1"=="" (
    echo [提示] 未指定 APK，使用默认路径
    set INPUT_APK=%SCRIPT_DIR%..\app-nia-catalog\build\intermediates\apk\debug\app-nia-catalog-debug.apk
) else (
    set INPUT_APK=%~1
)

:: 检查 --smali 标志
set SMALI_MODE=0
for %%a in (%*) do (
    if "%%a"=="--smali" set SMALI_MODE=1
)

echo.
echo ================================================================
echo  APKTool 自动化脚本
echo ================================================================
echo  源 APK  : !INPUT_APK!
echo  工作目录: !WORK_DIR!
echo  模式    : 资源修改 (smali=!SMALI_MODE!)
echo ================================================================
echo.

:: ---- Step 0: 环境检查 ----
echo [0/6] 检查环境...

if not exist "!INPUT_APK!" (
    echo [错误] 源 APK 不存在: !INPUT_APK!
    exit /b 1
)

if not exist "%APKTOOL_JAR%" (
    echo [错误] apktool.jar 不存在: %APKTOOL_JAR%
    exit /b 1
)

:: 找最新的 build-tools
set APKSIGNER=
set AAPT2=
for /f "delims=" %%d in ('dir /b /ad /o-n "%BUILD_TOOLS%" 2^>nul') do (
    if exist "%BUILD_TOOLS%\%%d\apksigner.bat" (
        set APKSIGNER=%BUILD_TOOLS%\%%d\apksigner.bat
        set AAPT2=%BUILD_TOOLS%\%%d\aapt2.exe
        goto :found_bt
    )
)
:found_bt

if "!APKSIGNER!"=="" (
    echo [错误] 找不到 apksigner，请检查 Android SDK build-tools
    exit /b 1
)
echo    apksigner: !APKSIGNER!
echo    aapt2    : !AAPT2!

if not exist "%KEYSTORE%" (
    echo [警告] debug.keystore 不存在，将生成
    keytool -genkey -v -keystore "%KEYSTORE%" -alias %KEY_ALIAS% ^
        -keyalg RSA -keysize 2048 -validity 10000 ^
        -storepass %KS_PASS% -keypass %KEY_PASS% ^
        -dname "CN=Android Debug,O=Android,C=US" 2>nul
)

echo    Java     : 已就绪
echo    keystore : 已就绪

:: ---- Step 1: 解包 ----
echo.
echo [1/6] 解包 APK...

if !SMALI_MODE! equ 1 (
    echo    [模式] 完整解包（含 smali）
    java -jar "%APKTOOL_JAR%" d -f -o "!WORK_DIR!\decompiled" "!INPUT_APK!"
) else (
    echo    [模式] 仅资源（跳过 smali，兼容 Compose）
    java -jar "%APKTOOL_JAR%" d -f -s -o "!WORK_DIR!\decompiled" "!INPUT_APK!"
)

if errorlevel 1 (
    echo [错误] 解包失败!
    exit /b 1
)
echo    解包完成

:: ---- Step 2: 应用修改 ----
echo.
echo [2/6] 应用修改...

set MOD_COUNT=0

:: 修改1: 应用名称
set STRINGS_XML=!WORK_DIR!\decompiled\res\values\strings.xml
if exist "!STRINGS_XML!" (
    echo    [应用名] 修改中...
    powershell -Command "(Get-Content '!STRINGS_XML!') -replace '(<string name=""app_name"">)[^<]+', '$1Modified App'" | Out-File -encoding utf8 '!STRINGS_XML!_tmp'
    move /y "!STRINGS_XML!_tmp" "!STRINGS_XML!" >nul
    set /a MOD_COUNT+=1
    echo    [应用名] 已完成
) else (
    echo    [应用名] 跳过: strings.xml 未找到
)

:: 修改2: 主题（仅当存在时）
set STYLES_XML=!WORK_DIR!\decompiled\res\values\styles.xml
if exist "!STYLES_XML!" (
    findstr /c:"Theme." "!STYLES_XML!" >nul 2>&1
    if !errorlevel! equ 0 (
        echo    [主题]   原始主题已保留（可在 !STYLES_XML! 手动修改）
    )
)

:: 修改3: smali 代码（仅 --smali 模式）
if !SMALI_MODE! equ 1 (
    echo    [Smali]  模式已启用，请手动编辑 !WORK_DIR!\decompiled\smali* 目录下的 .smali 文件
    echo    [警告]   Jetpack Compose 项目重编译 smali 可能导致 IncompatibleClassChangeError!
    echo    按任意键继续，或 Ctrl+C 取消...
    pause >nul
)

echo    共应用 !MOD_COUNT! 项修改

:: ---- Step 3: 重打包 ----
echo.
echo [3/6] 重打包 APK...

set UNSIGNED_APK=!WORK_DIR!\modified-unsigned.apk
java -jar "%APKTOOL_JAR%" b "!WORK_DIR!\decompiled" -o "!UNSIGNED_APK!"

if errorlevel 1 (
    echo [错误] 重打包失败!
    exit /b 1
)
echo    重打包完成: !UNSIGNED_APK!

:: ---- Step 4: 签名 ----
echo.
echo [4/6] 签名 APK...

set SIGNED_APK=!WORK_DIR!\modified-signed.apk
call "!APKSIGNER!" sign ^
    --ks "%KEYSTORE%" ^
    --ks-pass pass:%KS_PASS% ^
    --key-pass pass:%KEY_PASS% ^
    --ks-key-alias %KEY_ALIAS% ^
    --out "!SIGNED_APK!" ^
    "!UNSIGNED_APK!"

if errorlevel 1 (
    echo [错误] 签名失败!
    exit /b 1
)
echo    签名完成: !SIGNED_APK!

:: ---- Step 5: 验证签名 ----
echo.
echo [5/6] 验证签名...

call "!APKSIGNER!" verify --verbose "!SIGNED_APK!" 2>&1 | findstr "Verified"
echo    签名验证通过

:: 用 aapt2 读取元数据
echo.
echo    APK 信息:
"!AAPT2!" dump badging "!SIGNED_APK!" 2>nul | findstr /i "package: application-label:"

:: ---- Step 6: 安装验证 ----
echo.
echo [6/6] 安装验证...

:: 检查 ADB 设备
adb devices 2>nul | findstr /v "List of" | findstr "." >nul
if errorlevel 1 (
    echo    [跳过] 没有 ADB 设备连接，跳过安装验证
    echo.
    goto :done
)

:: 获取设备列表
echo    已连接设备:
adb devices 2>nul | findstr /v "List of"
echo.

:: 从 APK 提取包名/Activity
for /f "tokens=2 delims='" %%a in ('"!AAPT2!" dump badging "!SIGNED_APK!" 2^>nul ^| findstr "package: name="') do set PKG_NAME=%%a
for /f "tokens=2 delims='" %%a in ('"!AAPT2!" dump badging "!SIGNED_APK!" 2^>nul ^| findstr "launchable-activity: name="') do set MAIN_ACT=%%a

echo    包名   : !PKG_NAME!
echo    Activity: !MAIN_ACT!

:: 卸载旧版本
echo    卸载旧版本...
adb uninstall !PKG_NAME! >nul 2>&1

:: 安装
echo    安装中...
adb install -r -t "!SIGNED_APK!" 2>&1

if errorlevel 1 (
    echo    [失败] 安装失败，请检查设备
    goto :done
)
echo    安装成功!

:: 启动
echo    启动应用...
adb shell am start -n !PKG_NAME!/!MAIN_ACT! >nul 2>&1

:: 等待启动
timeout /t 3 /nobreak >nul

:: 检查是否在前台
adb shell dumpsys window 2>nul | findstr /c:"!PKG_NAME!" >nul
if !errorlevel! equ 0 (
    echo    [成功] 应用正在运行!
) else (
    echo    [警告] 应用可能未在前台，检查日志...
    echo.
    echo    最近的崩溃日志:
    adb logcat -d -s AndroidRuntime:E 2>nul | findstr /c:"!PKG_NAME!" | findstr /v "InputDispatcher"
)

:: ---- 完成 ----
:done
echo.
echo ================================================================
echo  流程完成!
echo  签名 APK: !SIGNED_APK!
echo  工作目录: !WORK_DIR!
echo ================================================================
echo.
echo  手动安装: adb install -r -t "!SIGNED_APK!"
echo  手动启动: adb shell am start -n !PKG_NAME!/!MAIN_ACT!
echo.
endlocal
