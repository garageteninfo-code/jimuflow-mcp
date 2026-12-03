# JimuFlow — 事務所の機器（はかり・複合機・レシートプリンター・バーコードリーダー）を AI につなぐ MCP コネクタ

**JimuFlow（ジムフロー）** は、お持ちの機器を、社内の AI（MCP または A2A に対応する AI。Claude Desktop など）から使えるようにする Windows のソフトです。

- **はかり**：Mettler Toledo・**MT-SICS**（LAN、または USB・RS-232 の COM ポート）
- **複合機**：スキャンは **eSCL（AirScan・Mopria）**、印刷は **IPP**、FAX
- **レシート・オーダープリンター**：**ESC/POS**（9100 番）
- **バーコードリーダー**：1行ずつ送る形（TCP、または USB・RS-232 の COM ポート）
- **取引先の AI**：**A2A**（相手ごとに許した機能だけ）

JimuFlow は、つないだ機器に「何ができるか」を聞き（MT-SICS の `I0`、eSCL の `ScannerCapabilities`、IPP の `operations-supported` など）、答えた機能だけを MCP の道具として AI に開きます。

**機器が動く前に、人が確かめます。** 初めは、機器を動かす機能（印刷・スキャン・ゼロ・風袋など）を AI が呼ぶたびに、担当者へ **メールまたは LINE** で確認が届きます。「はい」（または `1`）と返した時だけ動きます。任せてよい機能は、あとで「いつも」にできます。読むだけの機能（重さを読む・できることを聞く）は、確認なしで動きます。

> **このリポジトリには、説明書と設定の例だけが入っています。** JimuFlow 本体のソースコードは公開していません。ダウンロードは近日 **https://harvest-office.com** で公開します。

English: [README.md](README.md)

## お使いの AI とつなぐ

JimuFlow は、パソコンの中のプログラムを起動できる MCP の道具（Claude Desktop・Claude Code・Cursor・VS Code・Gemini CLI など）から使えます。取引先の AI は A2A でつながります。下の手順は Claude Desktop の例です。
1. 機器と同じ社内のネットワークにある Windows のパソコンに JimuFlow を入れ、開いたブラウザの画面で最初の設定を済ませます。
2. お使いの AI の道具の MCP の設定に、名前「jimuflow」、command `C:\Program Files\JimuFlow\jimuflow.exe`、args `--mcp` を足します。
3. Claude Desktop の例（`%APPDATA%\Claude\claude_desktop_config.json`）：[`examples/claude_desktop_config.json`](examples/claude_desktop_config.json)

```json
{
  "mcpServers": {
    "jimuflow": {
      "command": "C:\\Program Files\\JimuFlow\\jimuflow.exe",
      "args": ["--mcp"]
    }
  }
}
```

4. お使いの AI の道具を開き直します。JimuFlow が見つけた機器の機能が、道具として出てきます。

`jimuflow.exe --mcp` は、小さな中継（標準入出力）です。同じパソコンの中で動く JimuFlow（`127.0.0.1` だけ・パソコンの中の合い言葉つき）に MCP のやりとりを渡します。JimuFlow が止まっている時は、機器は動かず、AI にエラーが返ります。

## 対応機器（2026年12月時点）

| 機器 | 通信の形 | AI ができること（機器が対応していれば） |
|---|---|---|
| はかり（Mettler Toledo） | MT-SICS | 安定した重さ・すぐの重さを読む、ゼロ、風袋など（`I0` の答えのとおり） |
| 複合機 | eSCL・IPP | スキャン（原稿台・送り装置・色・解像度・形式）、PDF の印刷、FAX |
| レシート・オーダープリンター | ESC/POS | 伝票・ラベルの印刷（ラテン文字以外は画像で印刷） |
| バーコードリーダー | シリアル（TCP か COM） | 読み取ったコードを受け取る |
| 取引先の AI | A2A | 相手ごとに許した機能だけ |

一覧に無い機器は、対応工事（有料）でつなぎます。

## データの置き場所

機器とのやりとりは、お客さまのパソコンの中で行います。社外から届く物（取引先の AI・FAX のメール）は、封をした形で中継に置き、パソコンが受け取った時に消します（受け取られない物は7日で消去）。

## 料金

30日間無料（カードの登録は不要）。その後は月額：基本 9,800円＋口1つにつき 10,000円（税込・口1つ＝つなぐ機器1つ。プリンターは台数によらず1つ）。日本以外：基本 69米ドル＋口1つにつき 69米ドル。画面は35の言葉に対応しています。

## 問い合わせ

- ホームページ：https://harvest-office.com
- メール：garageten.info@gmail.com
- 作り手：HARVEST OFFICE（大阪）

キーワード：MCP サーバー、Model Context Protocol、Claude Desktop、A2A、人の承認（human-in-the-loop）、Mettler Toledo、MT-SICS、はかり、計量器、eSCL、AirScan、Mopria、IPP、複合機、スキャナー、FAX、ESC/POS、レシートプリンター、オーダープリンター、バーコードリーダー、RS-232、COM ポート、Windows
