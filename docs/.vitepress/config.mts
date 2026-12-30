import { defineConfig } from 'vitepress'

// 让 Markdown 构建与客户端路由把教程下载识别为文件，而不是 HTML 页面。
process.env.VITE_EXTRA_EXTENSIONS = [process.env.VITE_EXTRA_EXTENSIONS, 'fppx', 'fppplugin', 'wasm', 'py']
  .filter(Boolean).join(',')

// 仓库 Pages 默认使用子路径；自定义域名可设置 VITEPRESS_BASE=/。
export default defineConfig({
  lang: 'zh-CN',
  title: 'FFmpeg++',
  titleTemplate: ':title · 使用手册',
  description: 'FFmpeg++ 中文介绍与教程：开始之前、快速模式、节点编辑器、FPPX V3 节点文件、插件使用与完整接口、源码编译和术语表。',
  base: process.env.VITEPRESS_BASE || '/FFmpeg_plus_plus/',
  // 本机测量证据和未纳入版本控制的阶段记录保留在原处，不作为公开手册构建。
  srcExclude: ['reports/**', 'maintenance/plugin-memory-implementation-2026-11-30.md'],
  lastUpdated: true,
  cleanUrls: false,
  head: [['link', { rel: 'icon', href: (process.env.VITEPRESS_BASE || '/FFmpeg_plus_plus/') + 'images/app-icon.png' }]],
  themeConfig: {
    siteTitle: 'FFmpeg++ 使用手册',
    nav: [
      {
        "text": "开始之前",
        "link": "/guide/introduction"
      },
      {
        "text": "快速模式",
        "link": "/features/quick-config"
      },
      {
        "text": "节点编辑器",
        "link": "/nodes/"
      },
      {
        "text": "节点文件",
        "link": "/node-files/"
      },
      {
        "text": "插件与开发",
        "link": "/plugins/"
      },
      {
        "text": "编译",
        "link": "/build/"
      },
      {
        "text": "术语表",
        "link": "/reference/glossary"
      }
    ],
    sidebar: [
      {
        "text": "1 开始之前",
        "collapsed": false,
        "items": [
          {
            "text": "软件介绍与阅读路线",
            "link": "/guide/introduction"
          },
          {
            "text": "下载与首次启动",
            "link": "/guide/installation"
          },
          {
            "text": "界面导览",
            "link": "/guide/interface"
          },
          {
            "text": "完成第一个任务",
            "link": "/guide/first-task"
          },
          {
            "text": "搜索、命令与补全",
            "link": "/guide/search"
          }
        ]
      },
      {
        "text": "2 快速模式",
        "collapsed": true,
        "items": [
          {
            "text": "选择步骤、配置参数并运行",
            "link": "/features/quick-config"
          },
          {
            "text": "处理队列与输出结果",
            "link": "/features/queue"
          },
          {
            "text": "配置库与模板复用",
            "link": "/features/library"
          }
        ]
      },
      {
        "text": "3 节点编辑器",
        "collapsed": true,
        "items": [
          {
            "text": "编辑器入门",
            "link": "/nodes/"
          },
          {
            "text": "创建节点",
            "link": "/nodes/creation"
          },
          {
            "text": "编辑节点",
            "link": "/nodes/editing"
          },
          {
            "text": "连线与端口",
            "link": "/nodes/connections"
          },
          {
            "text": "画布与快捷操作",
            "link": "/nodes/canvas"
          },
          {
            "text": "视频处理节点",
            "link": "/nodes/video"
          },
          {
            "text": "音频处理节点",
            "link": "/nodes/audio"
          },
          {
            "text": "图片与通用处理节点",
            "link": "/nodes/image-common"
          },
          {
            "text": "容器与组合",
            "link": "/nodes/containers"
          },
          {
            "text": "逻辑门、计时器与循环块",
            "link": "/nodes/logic"
          },
          {
            "text": "全部节点类型速查",
            "link": "/nodes/catalog"
          },
          {
            "text": "预览、文档与执行校验",
            "link": "/nodes/preview-validation"
          },
          {
            "text": "保存、导出与草稿",
            "link": "/nodes/saving"
          },
          {
            "text": "常用流程实例",
            "link": "/nodes/recipes"
          }
        ]
      },
      {
        "text": "4 编写节点文件",
        "collapsed": true,
        "items": [
          {
            "text": "格式总览与编写路线",
            "link": "/node-files/"
          },
          {
            "text": "图形界面与手写第一张图",
            "link": "/node-files/first-file"
          },
          {
            "text": "图、节点与连线字段规范",
            "link": "/node-files/schema"
          },
          {
            "text": "逻辑控制与子链",
            "link": "/node-files/logic"
          },
          {
            "text": "封装、导入、迁移与调试",
            "link": "/node-files/pack-import"
          },
          {
            "text": "V3、V2 与旧格式",
            "link": "/node-files/formats"
          }
        ]
      },
      {
        "text": "5 插件：安装与使用",
        "collapsed": true,
        "items": [
          {
            "text": "插件功能与版本",
            "link": "/plugins/"
          },
          {
            "text": "Qt 插件能力与开发",
            "link": "/plugins/qt-capabilities"
          },
          {
            "text": "本地安装、授权与使用",
            "link": "/plugins/usage"
          },
          {
            "text": "插件市场与软件源",
            "link": "/plugins/marketplace"
          },
          {
            "text": "安全、兼容性与升级",
            "link": "/plugins/security"
          }
        ]
      },
      {
        "text": "6 编写插件",
        "collapsed": true,
        "items": [
          {
            "text": "编译并运行第一个插件",
            "link": "/plugins/getting-started"
          },
          {
            "text": "开发教程与清单设计",
            "link": "/plugins/development"
          },
          {
            "text": "软件提供的插件接口全集",
            "link": "/plugins/api"
          },
          {
            "text": "主题、壁纸与 AI 贡献",
            "link": "/plugins/contributions"
          },
          {
            "text": "语言、图标与 Agent 技能数据包",
            "link": "/development/plugin-data-packs"
          },
          {
            "text": "SDK 打包、验证与发布",
            "link": "/plugins/sdk"
          },
          {
            "text": "宿主内部架构",
            "link": "/plugins/architecture"
          }
        ]
      },
      {
        "text": "7 从源码编译",
        "collapsed": true,
        "items": [
          {
            "text": "克隆源码与准备工具链",
            "link": "/build/"
          },
          {
            "text": "Windows",
            "link": "/build/windows"
          },
          {
            "text": "Linux",
            "link": "/build/linux"
          },
          {
            "text": "macOS",
            "link": "/build/macos"
          },
          {
            "text": "Android",
            "link": "/build/android"
          },
          {
            "text": "构建产物与排障",
            "link": "/build/troubleshooting"
          }
        ]
      },
      {
        "text": "8 术语与常见问题",
        "collapsed": true,
        "items": [
          {
            "text": "术语表：通俗解释",
            "link": "/reference/glossary"
          },
          {
            "text": "常见问题",
            "link": "/reference/faq"
          },
          {
            "text": "版本与旧配置迁移",
            "link": "/reference/versions"
          },
          {
            "text": "快捷键",
            "link": "/reference/shortcuts"
          },
          {
            "text": "Android 与平台差异",
            "link": "/settings/platforms"
          }
        ]
      },
      {
        "text": "其他功能与设置",
        "collapsed": true,
        "items": [
          {
            "text": "项目与媒体导入",
            "link": "/features/project"
          },
          {
            "text": "AI 助手",
            "link": "/features/ai"
          },
          {
            "text": "MCP 接入",
            "link": "/features/mcp"
          },
          {
            "text": "日志与排障",
            "link": "/features/logs"
          },
          {
            "text": "通用与外观",
            "link": "/settings/appearance"
          },
          {
            "text": "编辑器设置",
            "link": "/settings/editor"
          },
          {
            "text": "输出、任务与通知",
            "link": "/settings/processing"
          },
          {
            "text": "高级、缓存与调试",
            "link": "/settings/advanced"
          },
          {
            "text": "更新与关于",
            "link": "/settings/about"
          }
        ]
      },
      {
        "text": "宿主开发与文档维护",
        "collapsed": true,
        "items": [
          {
            "text": "开发指南与系统架构",
            "link": "/development/"
          },
          {
            "text": "原生 FFI 与 JSON 协议",
            "link": "/development/backend-api"
          },
          {
            "text": "Android 通知适配",
            "link": "/build/android-notifications"
          },
          {
            "text": "维护与本地预览",
            "link": "/deployment/local"
          },
          {
            "text": "部署到 GitHub Pages",
            "link": "/deployment/github-pages"
          }
        ]
      }
    ],
    outline: { level: [2, 3], label: '本页目录' },
    docFooter: { prev: '上一篇', next: '下一篇' },
    lastUpdated: { text: '最后更新' },
    darkModeSwitchLabel: '外观',
    sidebarMenuLabel: '章节目录',
    returnToTopLabel: '回到顶部',
    notFound: { title: '页面未找到', quote: '请返回首页或使用搜索查找相关内容。', linkText: '返回首页', linkLabel: '返回首页' },
    socialLinks: [{ icon: 'github', link: 'https://github.com/lvbaoshigao/FFmpeg_plus_plus' }],
    editLink: { pattern: 'https://github.com/lvbaoshigao/FFmpeg_plus_plus/edit/qt-ui-port/docs/:path', text: '在 GitHub 上编辑本页' },
    search: {
      provider: 'local',
      options: {
        miniSearch: {
          options: {
            tokenize(text) {
              return [...new Intl.Segmenter('zh-CN', { granularity: 'word' }).segment(text)]
                .filter(part => part.isWordLike).map(part => part.segment.toLowerCase())
            }
          },
          searchOptions: { prefix: true, fuzzy: 0.2, boost: { title: 4, text: 2, titles: 1 } }
        },
        locales: { root: { translations: {
          button: { buttonText: '搜索手册', buttonAriaLabel: '搜索手册' },
          modal: { displayDetails: '显示详细列表', resetButtonTitle: '清空搜索', backButtonTitle: '返回', noResultsText: '未找到匹配结果，请尝试其他关键词', footer: { selectText: '选择', navigateText: '切换', closeText: '关闭' } }
        } } }
      }
    },
    footer: { message: 'Qt 桌面指南按 2026-12-30 工作区核对 · Flutter 历史内容以各页范围提示为准' }
  }
})
