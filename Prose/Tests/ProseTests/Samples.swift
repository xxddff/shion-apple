/// 几篇像样的回答，各种写法都混着。流式和测速用。
enum Samples {
    static let all = [styles, japanese, addresses, math, steps, table, blocks, code]

    static let styles = """
    这是**重点：**一定要看*斜体*和~~旧价：~~新价，**“引用”**也算。***又粗又斜***，**粗里有 *斜***。

    先看 `config.json`，再看[官方文档](https://docs.example.com/a_(b)?c=1&d=2)，图在这：![架构图](https://example.com/a.png "总览")。
    """

    static let japanese = "これは**「重要」**です。**注意：**必ず田中さんに確認してください。料金は 3~5 日で `~/work` にあります。"

    static let addresses = """
    Use **`git push`** first. See https://example.com/guide_(v2), then ask 山田さん。<https://example.com/a> 也行，www.example.com 也行。
    区间 [0, 1) 和 [注] 不是链接，2 * 3、*.sh 也不是斜体！A&B 和&nbsp;空格。
    """

    static let math = #"""
    能量是 $E = mc^2$，损失 \(L = \{x_i * y_i\}\)，价格从 $5 涨到 $10，`$HOME` 不是公式。

    $$
    \sum_{i=1}^{n} w_i x_i, \quad a \\ b
    $$

    其中 $w_i$ 是权重：
    \[
    w_i = \frac{1}{n}
    \]
    就这些。
    """#

    static let steps = """
    按下面三步来：

    1. **安装依赖：**
       ```bash
       python3 -m venv .venv
       ```
    2. 写脚本：
       ```python
       def load(path):
           with open(path) as f:

               return f.read()
       ```
       - 子项一
       - 子项二
    3. 看结果：

       | 字段 | 类型 |
       |---|---|
       | $x$ | int |

    - [x] 山田さん做完了
    - [ ] 性能优化
      - [ ] 田中さん还没做

    * 换一种记号
    """

    static let table = """
    三个模型对比：

    | 模型 | 价格 | 备注 |
    |:---|---:|:---:|
    | Claude | $3 | **推荐** |
    | 其他<br>型号 | $2.5 | `a|b` 和 $x^2$ |

    就这些。
    """

    static let blocks = """
    # 第一步 #1

    正文
    - 紧跟着的列表

    *床前明月光，
    疑是地上霜。*
    ---

    ## 第二步：**清洗**数据

    > 引用里也有**粗体**
    > 和第二行
    >
    > ```sh
    > ls
    > ```
    >
    > > 再套一层

    ***

    <details>
    <summary>展开</summary>
    里面有 a<br>b 和脚注[^1]
    </details>

    [^1]: 说明写在这里
    """

    /// 代码里什么都不动。
    static let code = """
    ~~~markdown
    **不是粗体** $5 `a`
    ```
    里面的围栏
    ```
    ~~~

    ```
    | a | b |
    |---|---|
    $$ x $$
    ```
    """
}
