# trap-agent

自分の Claude か ChatGPT のプランで動く、自分用の AI Bot を traQ に立てるためのリポジトリです。
使いたい人が、それぞれ自分のプランで自分の Bot を立てます。チームや部でまとめて契約・運用する物ではなく、使わない人がすることはありません。

- **障害を調べる:** 投稿の URL を貼って「これ調べて」と頼むと、過去の似た件と直し方、次に見る所を返します
- **見落としを減らす:** 自分が返事をしていない投稿と締切を、毎朝 DM にまとめ、返事の下書きも付けます
- **開発を任せる:** Issue を渡すと、直して差分を見せ、OK を出すと PR にします（GitHub をつないだとき）

Bot は自分の PC かサーバーの Docker で動き、それが起きている間だけ返事をします。

![traQ でアラートの調査を頼み、Bot が原因の見当と次に見る所を返した画面](docs/alert.png)

（人も投稿も数字も、試し用に作った物です）

中身は motoki317 さんの [noctiluca](https://github.com/motoki317/noctiluca)（MIT）です。ここにあるのは、traP 用の入れ方と、AI に渡す[動き方](agent/traP.md)・[手順](agent/手順.md)だけです。

## 用意する物
- Claude（Pro 以上）か ChatGPT のプラン。ChatGPT は無料プランでも動きますが、使える量は少なめです
- Docker と git。ディスクは 1GB ほど使います。Windows は WSL2 の中で打ちます
- 部内の投稿を読ませるので、会話を学習に使わせない設定にしておく（Claude は「設定 → プライバシー」、ChatGPT は「設定 → データコントロール」）

## 始める
**1. Bot を作る。** [BOT Console](https://bot-console.trap.jp) で「新規作成」

| 欄 | 入れる物 |
|---|---|
| BOT ID | `ai_自分のID` など16字まで。あとから変えられません |
| 説明 | `持ち主の頼みで、調べもの・まとめ・開発を手伝う AI。頼みに要る投稿を、持ち主の AI サービスに送る` |
| 動作モード | WebSocket |

できたら、詳細の「購読イベント」で `MENTION_MESSAGE_CREATED`・`DIRECT_MESSAGE_CREATED`・`BOT_MESSAGE_STAMPS_UPDATED` の3つを選び、「認証情報」のアクセストークンをコピーします。

**2. 入れる。** 聞かれるのは traP ID・プラン・トークンの3つです。続けて出る URL をブラウザで開き、自分のプランでログインします（Claude は、そのあと画面に出るトークンを貼ります）。終わると、そのまま動き始めます
```sh
git clone https://github.com/pikachu0310/trap-agent && cd trap-agent
./setup.sh
```

**3. 頼む。** 自分の Bot に DM で「自己紹介して」と送ります。公開の投稿を読んで、あなたのことと、いま手伝えそうなことを返してくれます。チャンネルでは `@BOT_…` を付けて呼びます
```
#team/SysAd と #random で、自分が返事してないものと締切をまとめて。毎朝9時にも送って
この障害、前にも似たのあった？ どう直したかも教えて（投稿の URL）
```

## 要る人だけ
| できること | 打つもの |
|---|---|
| Grafana のメトリクスとログを読んで、アラートを調べる | `./setup.sh grafana` |
| Wiki と CodiMD も調べる | `./setup.sh search` |
| Issue を直して PR を出す | `./setup.sh github` |

打つと、そのまま Bot も動かし直します。

`grafana` では、Grafana MCP のユーザー名とパスワードを聞かれます。もう共有されている人だけが使えます。入れたら、アラートの投稿の URL を付けて「このアラート調べて」と頼みます。読むだけで、書く操作はできません。本物の Grafana ではまだ試していないので、つながらなかったら教えてください。

## 自分用に育てる
- **直してほしいことは、その場で言う。** 覚えて、次から直ります。好み・進めていること・よく見るチャンネルも覚えていきます
- **口調や性格を変える:** `~/.config/trap-agent/memory/owner/soul.md`。自分のことを書いておく所は、同じ場所の `user.md`。書いたら `./setup.sh start`
- **頭の良さと使う量:** 初めは Claude が Opus、考える量はどちらのプランも high です。プランの枠がきついときは、`config.yaml` の `--effort`（ChatGPT は `.codex/config.toml`）を `medium` に下げます

## 約束
- **traQ を AI の投稿で埋めない。** 返事は1回の頼みに1通、毎朝のまとめは DM に送るよう、AI に指示してあります。守らなかったら、[traP.md](agent/traP.md) を直しましょう
- **AI を使わない人を困らせない。** 分かったことは、AI なしで読める形で元のチャンネルや Wiki に残します。AI を使うのが前提の頼み方や手順にはしません
- **自分の頼みだけに使う。** 自分のプランでほかの人の頼みに答えることは、[Claude](https://code.claude.com/docs/en/legal-and-compliance) でも [ChatGPT](https://openai.com/policies/sign-in-with-chatgpt-terms/) でも認められていません。ほかの人の呼びかけには反応しない設定（`~/.config/trap-agent/config.yaml` の `trust: {}`）にしてあるので、消さないでください

## AI が触れる物
- PC のファイルは `~/.config/trap-agent` の中だけです。ここには Bot のトークンと、足したときの Grafana・GitHub の認証情報も入っていて、AI からも読めます。渡して困る権限は足さないでください
- Claude や ChatGPT につないである Gmail や Drive は、Bot からは使えません

## 困ったとき
- **返事が来ない:** Bot との DM を見る。失敗した理由は、チャンネルで呼んだときも DM に届きます。`401` とあれば `./setup.sh login` のあと `./setup.sh start`。DM にも無ければ `./setup.sh log` と、購読イベントの3つを見る
- **PC を止めていた:** Docker が起動すれば Bot も動き出し、止まっていた間の頼みに答えます（24時間以内・200件まで）
- **ほかのこと:** traQ の `#team/SysAd/genAI` へ

| したいこと | 打つもの |
|---|---|
| 新しい手順を取り込む | `./setup.sh update` |
| 止める・また動かす | `./setup.sh stop` ・ `./setup.sh start` |
| やめる | `docker rm -f trap-agent` のあと、BOT Console で Bot を消し、`~/.config/trap-agent` を消す |

直したい手順や足したい使い方があれば、[agent/手順.md](agent/手順.md) への PR を歓迎します。
