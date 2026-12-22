# 对象关系网

从资料页、并排阅读栏、洞察详情或讨论标题菜单打开「对象关系网」。点节点继续沿关系浏览，点「打开」进入对应的工作区。顶端可以返回上一步或直接回到起点。

## 核对和纠正

服务端启用关系核对后，关系网可以显示从资料提取的候选和聊天模型提出的改动。两者都需要人工确认。仅仅打开、搜索或收到提议不会创建已确认关系。

1. 从回答下的「核对关系网提议」进入本轮提议，或在关系网打开「关系核对」。逐条核对原文、行号、理由和影响范围。
2. 例如先确认新建「追踪研究」，再确认它资助「实验二」。新对象还未确认时，依赖它的关系会提示先处理对象。
3. 合并「小林」与「林遥」前会列出保留对象和转移的关系。再次确认后，旧名称仍可作为别名查找。纠正后测间隔时，先核对从「一周」改为「两周」的原话。
4. 忽略的提议可从历史中重新核对。已确认的改动可以按依赖顺序撤回。原始问答、文件、分支固定设置和外部任务保持不变。
5. 对于从资料提取的候选，可选择已有对象、指定生效日期、标明替代的旧决定，或填写纠正理由。原始引文会保留。撤回不会自动恢复更早的决定。

打开关系网、回到前台和手动刷新都会获取最新关系。另一台设备已改过同一条记录时，需要重新核对。已删除、版本不符或被当前分支屏蔽的来源不会生成可用关系。搜索支持对象标题、原问题片段、结论、页码和录音时间。路径表示记录之间的联系，决定的理由需要回到原讨论核实。

## 用一篇论文试一遍

在 Mac 上运行本分支的工程，启动参数使用 `--shion-demo-preview --shion-lang zh-Hans`。离线演示使用合成内容。

1. 在「后测间隔怎么定」的回答下打开并排阅读，从 `Longitudinal_Methods.pdf` 进入关系网。
2. 主分支的结论是 4 月 22 日做两周后测。论文在主分支仅用于长期关联，在「一周方案」分支已固定。展开主分支的回答记录，点原问题可以回到对应问答。草稿和单轮引用选择都保留。
3. 从论文搜索 `Weekly`，查看经过「第 8 周随访流失条件化导致的对撞偏倚风险」到达组会录音的路径。返回洞察，可以看到论文第 12 页和录音 14:22 的来源定位。演示只含样例数据，实际跳页和播放需要可用的原件。
4. 回到论文，点「试连」，填写关系「所属项目」，新建临时对象「记忆保持研究」。继续连接实验、负责人和待办，再从论文查找待办。也可以直接连接两个尚未相连的已有对象。
5. 「撤回上一条」逐条撤销试连。关闭关系网或进入工作区后，试连全部清除。再次打开，只能看到真实记录支持的关系。

## 怎样读这些关系

| 看到的内容 | 数据来自哪里 | 对后续回答的影响 |
|---|---|---|
| 你或 Shion 建立的关联 | 分支当前的 `linked_by` | 供查找，关联本身不载入正文 |
| 固定 | 分支当前的 `pinned_by` | 下轮尝试载入，仍受可用性和预算限制 |
| 屏蔽 | 分支当前的 `blocked` | 优先于固定。关系网停用该边的跳转和路径查找，历史次数仍可见 |
| 回答收到的来源 | 已完成回答中有调用、发送字符数大于零且状态为 `sent` 或 `truncated` 的来源记录 | 仅证明材料进入过模型输入，无法据此断定回答引用了它。解除关联不会抹去历史记录 |
| 洞察依据、插问、分支结论 | 资料 ID、明确的返回位置、分支的 `decision` | 保留各自的含义。搜索使用对象标题、分支名、同名文件的相对路径和结论 |
| 试连 | 打开关系网期间的临时状态 | 不创建服务端对象，不改动上下文、记忆或外部任务 |

本地关系来自当前可见的讨论分支、资料、未归档洞察、已有绑定中的记忆和本机已载入的回答。新设备上可能暂时看不到仅用过一次的资料。选「载入分支对话」会通过现有接口请求选中分支的完整历史。打开图和搜索不批量读取历史，也不调用模型。相同文件名、同名讨论和语义相似度都不会自动产生关系。

## 复核

[数据与路径查询](Sources/ShionKit/ShionObjectGraph.swift) · [跳转校验](Sources/ShionKit/ShionGraphNavigation.swift) · [原生界面](Sources/ShionUI/ObjectGraphView.swift)

```sh
python3 scripts/codegen_swift.py --check
swift test --filter 'ShionObjectGraphTests|ShionGraphNavigationTests|GraphReviewTests|GraphMaintenanceTests'
swift test --filter 'NativeWindowTests/test(ObjectGraph|RelationReview|ChatGraph)'
```

使用 Xcode 的 iOS 测试目标运行 `ShionIOSUITests/testPaperGraphFindsSeminarThroughInsight`。Mac 和模拟器验收需使用 Apple SDK。

[协议样本](Tests/ShionProtocolTests/Fixtures/object-graph.json)使用隔离 SQLite 库、合成论文和固定的模型输出。关闭自动召回后，依次验证仅关联、单轮引用、固定后两模型对比、屏蔽、解除屏蔽并取消固定、解除关联并重启。六个检查点累计匹配的回答数依次为 **0、1、2、2、2、2**。同一回答内多个模型收到这篇论文只计一条，仍可看到对应模型。最后一步只读取历史。

[提议详情](Sources/ShionUI/GraphChangeEditor.swift) · [核对列表](Sources/ShionUI/GraphReviewView.swift) · [客户端核对与同步](Sources/ShionKit/ShionGraphReview.swift) · [聊天提议联测](Tests/ShionProtocolTests/GraphMaintenanceTests.swift) · [提取候选联测](Tests/ShionProtocolTests/GraphReviewTests.swift)

## 原生联测

`ShionGraphMac` 和 `ShionGraphIOS` 两个 Xcode 方案共用 [GraphFlowTests](Tests/GraphUITests/GraphFlowTests.swift)。这组测试专用于全新环境。配套测试网关只监听 `127.0.0.1:18088`，使用独立的合成资料库。通过 Xcode 测试进程环境提供 `SHION_GRAPH_UI_TOKEN`。测试从正常的首次配置页面登录，经过回答、提议列表、逐项核对、合并确认、忽略和恢复，再回到关系网。截图保存在测试结果的附件中。应用启动流程不读取测试凭据。
