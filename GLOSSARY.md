# rcmm 系统服务

本文件记录系统服务管理的领域术语。项目既有菜单项术语见 [CONTEXT.md](CONTEXT.md)。

## Language

**System Service（系统服务）**

macOS 或应用提供、可从“服务”菜单访问的一项操作，例如“新建位于文件夹位置的终端窗口”和“New Ghostty Tab Here”。

_Avoid_ 使用“系统菜单项”指代系统服务，该词在项目中已有 rcmm 内置功能的含义。

**Service Enablement（服务启用状态）**

当前 macOS 用户允许系统呈现某项**系统服务**的状态，变更可能影响多个应用。启用后是否出现在某次菜单中，还取决于**服务适用条件**。

**Service Applicability（服务适用条件）**

某项**系统服务**对调用应用与当前选中内容的要求，例如接收文件、文件夹或文件路径文本。

**Built-in Menu Item（rcmm 内置菜单项）**

rcmm 随应用提供的预置右键操作，例如拷贝路径和清理 node_modules。同一功能可以同时具有内置菜单项和**系统服务**两个入口，各入口具有独立的启用状态。

_Avoid_ 系统菜单项、内置系统菜单项。
