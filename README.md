# 智慧西法大 · NWUnext

面向西北政法大学学生的非官方 Windows 教务客户端。Flutter / prism_ui 界面，Rust 本地服务，WebView2 桌面窗口。本项目与学校无隶属关系。

[下载最新 Windows 版本](https://github.com/bairan503/NWUnext/releases/latest) · [报告问题](https://github.com/bairan503/NWUnext/issues)

## 使用

将 Windows x64 压缩包完整解压到可写目录，运行「智慧西法大.exe」。需要 WebView2 Evergreen Runtime。更新时退出旧版本并解压新版到新目录；不要将账号文件、WebView2 目录或抓包附到 issue。

- 课程表、培养计划、教学评教、选课与正选蹲课。蹲课仅在明确的正选轮次开放，开始前请核对课程。学校限流时会退避或停止。
- 首页保留问候与应用入口，侧栏按同样顺序排列。个人资料移至「个人信息」。
- 课程与教学：课程表、选课、预选结果查询、全校开课查询、查看校历、教学评教。
- 学业与培养：我的成绩、我的预警、培养计划、毕业论文、课程替代申请、学生学分认定。
- 考试与事务：补考报名、缓考申请、重修报名、教室借用、教师补课确认、个人信息。
- 记录和状态由客户端读取。申请、报名、确认及附件在独立教务窗口按学校流程操作，提交后返回刷新。每次只保留一个办理窗口，切换账户或打开另一项办理前请先保存表单。未开放时以学校提示为准。
- 程序设置：跟随系统或固定亮暗、六种主题色、十张校园壁纸及默认渐变。手动检查更新时只访问 GitHub Releases，打开发布页下载，不会后台执行新程序。
- 教务服务查询缓存仅保留在当前账号页面内，45 秒过期，手动刷新跳过缓存。请使用刷新查看刚更新的记录。账户数据由 Windows DPAPI 在当前用户下保护，外观配置保存在 %APPDATA% 下的 NWU课表/appearance.json。

## 从源码构建

Windows x64，Flutter 3.50.3 / Dart 3.14、Rust stable GNU 工具链及 MinGW-w64 binutils。将所需工具加入 PATH。在 PowerShell 中执行：

```powershell
cd nwu-rs
cargo test --locked -p nwu-core --lib
cargo build --locked --release
cd ../nwu-flutter
flutter pub get
flutter analyze lib test
flutter test
flutter build web --release --no-web-resources-cdn --web-content-hash
cd ..
nwu-rs/target/release/nwu-host.exe --web-root nwu-flutter/build/web
```

发布时将 web 文件夹与 nwu-host.exe 放在同一目录，并按目标环境配齐 WebView2Loader 和 MinGW 运行时 DLL。Rust 的 NWU_REPOSITORY 编译期变量可指定 fork 的 owner/repository。离线测试不需要教务凭据；涉及本地私有样本的附加断言在样本缺失时跳过。

## 许可与素材

自有代码以 [MIT](LICENSE) 提供。包含 prism_ui 的完整组合发行版按 [GPLv3](COPYING) 分发，详见 [第三方说明](THIRD_PARTY_NOTICES.md)。prism_ui 在第三方目录中保留许可证和修改说明。校徽及校园照片不适用上述开源许可，权利归原权利人。校徽来源：[西北政法大学校徽释义](https://www.nwupl.edu.cn/hjgk/whbs/62325.htm)；轮播图来自学校统一认证页 /authserver/cusTheme/customStatic/web/images/ 下的 bg01.jpg、bg02.jpg、bg03.jpg、bg04.png，已缩放用于本地显示。第 5–10 张为西北政法大学校园号发布的[西法大限定壁纸](https://xyh.univs.cn/a/xyh_xyh_xbzfdx/250310/1992824.shtml)，原始尺寸 1080 × 1920，桌面按窗口比例居中显示。
