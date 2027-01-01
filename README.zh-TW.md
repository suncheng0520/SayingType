# SayingType

**Speak as you think.**<br>照著你思考的方式說話。

[English](README.md) | 繁體中文

給 Apple Silicon Mac 用的繁體中文語音輸入，辨識和修正都在本機完成。

按住一個鍵，說話，放開。你說的話會在自己的 Mac 上辨識，用台灣的繁體中文寫進你正在用的 app，就在游標的位置。什麼都不會離開這台電腦。這是它的目標，今天做到哪裡，看下面的「目前狀態」。

## 原則

**Don't rewrite me. Understand me.** 別改寫我，聽懂我。你說了什麼，寫下來的就是什麼。系統只修辨識弄錯的地方：專有名詞、書名、混進來的簡體字、半形標點和空格。它不替你潤飾句子，不補你沒說的事，也不幫你整理論點。

處理的順序固定是字典、規則引擎、LLM。前兩層做的改動都說得出理由，可以復原，也可以測試；LLM 靠的是機率，做不到這些，所以排在最後。

## 一個例子

這是驗收案例 001，每次跑測試都會檢查。輸入：

```
我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。
```

輸出：

```
我昨天讀《奧德賽》和《鼠疫》，我覺得卡繆對「荒謬」的處理跟《異鄉人》有點不同。
```

看那兩個「跟」。第一個連接兩個書名，所以寫成「和」；第二個連接的是一段話和一個書名，照你說的留著。如果有一條規則把所有的「跟」都換成「和」，看起來像在整理標點，其實是在對你的句子表示意見。所以規則讀的是字典標出來的詞和類別，不直接讀原始的字串。

## 目前狀態

做好了、現在就能用的：

- 文字處理流程：簡體轉繁體、字典、規則引擎，順序固定。模式有 `raw` 和 `correct`。
- `sayingtype correct`：直接拿一句文字跑完整個流程，不需要聲音。
- `sayingtype transcribe`：從音檔開始，辨識之後接著跑整個流程，從頭到尾都能用。
- 兩個引擎。預設是跑在 MLX 上的 Qwen3-ASR 1.7B，在這個 repo 裡直接用 mlx-swift 寫成，沒有套用別人的封裝：tokenizer、聲音特徵、兩個神經網路、用 SHA-256 核對的下載都在裡面。另一個是透過 WhisperKit 跑的 OpenAI large-v3-turbo，用 `--model openai_whisper-large-v3-v20240930` 或在 app 的設定裡選。拿一個人念的 25 句話來量，修正後的錯字率是 15.4% 和 15.0%，兩個一樣準；其中大約 11 個百分點是念的人沒有照稿念。Qwen3-ASR 0.23 秒就有結果，Whisper 要 0.87 秒。說話中途停頓時，Qwen3-ASR 的文字和標點都還在，Whisper 會漏掉逗號，有時連最後說的話也漏掉。再加上錄音的那個人實際用過之後選了它，所以預設是 Qwen3-ASR。到目前為止只量過一個人的聲音。沒有人說話時，兩個引擎都不會寫出東西。見 [docs/measurements.md](docs/measurements.md) 第 24、25、34 節。
- 第三個引擎是 macOS 內建的語音辨識，只在本機執行，不用下載任何東西。它最快，0.15 秒；同樣的 25 句話也最不準，錯字率 21.5%，差距大多在英文單字和數字。它從來不寫句號。說話的人一停頓，它就把結果切成一段一段，每一段都會留下來；第 43 節。
- `sayingtype bench-record` 和 `sayingtype bench`：錄下你自己念的句子，再用你的聲音替每個引擎打分數。macOS 只讓 app 使用內建的辨識，所以那個引擎要用 `./Scripts/as-app.sh bench --models apple-speech` 來測，指令會以 app 的身分執行。
- `SayingType.app`，選單列上的 app：按住右邊的 Command 半秒，聽到提示音開始說，說完放開。它會錄音、辨識、修正，再寫進游標的位置。已經有人實際拿來聽寫，原生的文字欄位確定寫得進去；有些 app 不會說明輸入框在哪裡，這時改用貼上，是不是都貼得進去，還沒有確認。
- 用滑鼠也可以，要先在設定裡打開：在想輸入的地方按住左鍵不動三秒，游標旁的圓圈一滿就開始錄，不必等你放開，之後手上什麼都不用按。移動滑鼠之前先放開左鍵：按著移動就是拖曳，可能會選到一段文字，接著被聽寫的內容取代。按兩下中鍵，或點一下指示器，就會輸入；按 Esc 則丟掉。圓圈滿之前動過的都不算，所以平常的拖曳和選取不受影響。提出這個功能的人用過，說可以用；開始之後再拖曳，各個 app 會有什麼反應，還沒有人回報。第 49 節。
- 說話時可以在指示器裡看到文字，Qwen3-ASR 大約慢四分之一秒，Whisper 慢一秒。這只是預覽，真正輸入的是你放開之後，拿整段錄音重新辨識一次的結果。`sayingtype live file.wav` 會照說話的速度把錄音放給引擎，印出預覽在什麼時候會顯示什麼。這個功能預設關閉，因為看到一個字寫錯，人就會從正在說的話裡分心。第 26、46 節。
- 寫進去的句子只會得到一個詞，「輸入成功」或「已貼上」，不到一秒就消失。沒寫進去的會說明原因，句子已經放在剪貼簿。按了鍵但沒說話，會顯示「沒有聽到內容」，不當成失敗。app 會留著最近一百句：選單的「歷史記錄」列出最新的二十句，點一下就複製，全部的句子在歷史記錄視窗裡。這些只在記憶體裡，關掉 app 就沒了；在設定裡打開保留之後，句子才會以文字存在這台 Mac 上，留最新的 20,000 句或 50 MB，重開 app 還在。第 41、45、50 節。
- `sayingtype words` 統計你保留下來的句子：最常用的詞、一再出現的名字、同音但寫法不同的詞（程式和城市）、聽起來像字典裡的詞卻寫成別的字，每一項都附上所在句子的片段。它只提出建議，什麼都不寫入，要加哪些由你決定。第 50 節。
- 歷史記錄視窗會列出這些句子，以及字典和規則在每一句裡改了什麼。有詞寫錯，就在那裡告訴它應該是什麼，先看句子會變成什麼樣子，下一句起就會寫對。在終端機用 `sayingtype teach` 也一樣。第 38 節。
- 設定視窗：用哪個鍵、哪支麥克風、哪個模型，要修正多少，選哪個情境，權限給了沒有，個人字典放在哪裡。麥克風可以固定用同一支，這樣戴上藍牙耳機時，錄音不會換到耳機上，耳機也不會掉到通話音質。每個設定的說明平常收著，按名稱旁邊的 ⓘ 才會在下面展開；有問題、需要處理的事一直看得到。第 55 節。
- 798 個測試，分成 83 個 suite，全部通過。其中 6 個要裝了 Qwen3-ASR 模型才會跑；16 個會把介面畫出來或顯示在螢幕上，或去問開著的 app 鍵盤焦點在哪裡，要特別指定才會跑；另外 5 個用螢幕閱讀器的方式讀設定視窗，系統不提供這些資訊時就跳過。驗收案例 001 和 002 都通過。

還沒做的：

- Polish 模式。型別裡有這個模式，流程裡那一段還是空的。

## 開始使用

需要 Apple Silicon 的 Mac，以及 Xcode 27 附的 Swift 6.4。沒有 Xcode 專案檔，全部用 SwiftPM。

```bash
xcodebuild -downloadComponent MetalToolchain   # 做一次就好；MLX 的 GPU 程式靠它編譯
swift build
```

沒有 Metal Toolchain，MLX 的 shader 就不會編譯，Qwen3-ASR 引擎也跑不起來。Xcode 不會自己裝這個元件。

如果出現 `Undefined symbols: PackageDescription.Package.__allocating_init(...)`，表示目前用的是 Command Line Tools，而且裡面的介面檔已經過期。這個專案最早就是在那種環境下開發的。用 `xcode-select` 切換到 Xcode，或重裝那套工具（`sudo rm -rf /Library/Developer/CommandLineTools && xcode-select --install`）。

接著拿一句文字跑整個流程：

```bash
swift run sayingtype correct --profile writing "我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。"
```

或是從音檔開始。範例錄音不在 repo 裡，第一行指令會用系統的中文語音把它們合成出來。第一次辨識會下載 2.5 GB 的模型，存到 `~/Library/Application Support/SayingType/models`，之後就不再用到網路。

```bash
./Scripts/make-fixture-audio.sh   # 做一次就好；產生範例錄音
swift run -c release sayingtype transcribe Tests/Fixtures/audio/acceptance-001.wav
```

請用 release 編譯，MLX 沒有最佳化會慢三倍。

改用 Whisper 的話，第一次會下載 1.5 GB：

```bash
swift run sayingtype transcribe --model openai_whisper-large-v3-v20240930 Tests/Fixtures/audio/acceptance-001.wav
```

範例錄音是合成的，Whisper 會把裡面兩個名字聽錯，字典再把它們改對。`--vocabulary-tokens 60` 會先把一些字典裡的詞告訴引擎，代價是每一句都變慢。用真人的聲音和一份很大的個人字典量過，多花的時間沒有換到任何好處，所以要你指定才會送。

## 看它改了什麼

加上 `--explain`，修正後的文字會印在 stdout，每個改動各印一行在 stderr，寫出是哪一層、哪條規則或字典的哪個類別改的：

```
$ swift run sayingtype correct --profile writing --explain "我昨天讀奧德賽跟鼠疫，我覺得卡繆對荒謬的處理跟異鄉人有點不同。"
我昨天讀《奧德賽》和《鼠疫》，我覺得卡繆對「荒謬」的處理跟《異鄉人》有點不同。

  奧德賽 -> 《奧德賽》   [dictionary: books]
  跟 -> 和   [rule: conjunction.between-book-titles]
  鼠疫 -> 《鼠疫》   [dictionary: books]
  荒謬 -> 「荒謬」   [dictionary: concepts]
  異鄉人 -> 《異鄉人》   [dictionary: books]
```

一共五處改動。「卡繆」不在裡面，因為它本來就是對的。

## 字典

字典是 repo 根目錄下的 YAML 檔，一個類別一個檔。最上層的鍵就是類別名稱，規則靠它判斷。下面這條來自 `dictionary/books.yaml`：

```yaml
books:
  - canonical: "《鼠疫》"
    aliases:
      - "鼠疫"
    match: exact      # 鼠疫和數億、樹葉聽起來太像，這一條絕對不用聲音比對
    note: "Camus, La Peste"
```

要加詞，就在對應的檔案裡補上一條；只在某個專案裡才對的詞，放到 `dictionary/projects/<name>.yaml`。載入順序是 `global.yaml`、各主題的檔案、`projects/`，有衝突時後面的算數。

你自己的詞彙不該放進公開的 repo，裡面會有你認識的人的名字。它放在 `~/Library/Application Support/SayingType/dictionary/`，格式相同，在上面這些之後才載入，所以有衝突時以你的寫法為準。如果你在別處已經有詞彙表和修正表，`sayingtype import-vocabulary --terms terms.yaml --corrections corrections.yaml` 可以把它們轉過來，日後有更新，再跑一次就好。

最快的加法，是看到詞寫錯時直接告訴它：在 app 的歷史記錄視窗用「教它一個詞」，或是

```bash
sayingtype teach --try "我讀歐迪西跟鼠疫" 歐迪西 奧德賽
```

它會印出句子改之前和改之後的樣子，再把這個詞存進那個資料夾的 `added-in-app.yaml`。這個檔案歸 app 管，最後才讀，也是 app 唯一會寫的檔案；你自己維護的檔案，它不會碰。裡面的每一條都寫著 `extends: true`，意思是替既有的詞多加一個別名，類別和條件留在原本宣告的地方，所以上面那個書名對規則來說仍然是書。

字典的意思是：這個詞一律寫成另一個詞。有些字要看前後文才知道寫錯了，這種就用你自己的規則，放在 `~/Library/Application Support/SayingType/rules/`，格式和 `rules/` 一樣。不管選哪個情境，它們都接在內建規則之後執行：

```yaml
rules:
  - id: personal.see-you-tomorrow
    match: { regex: "(明天)在(見)" }
    replace: "$1再$2"
disable:
  - spacing.han-then-latin        # 你不想要的內建規則
enable:
  - fillers.hesitation-clause     # 要你打開才會啟用的內建規則
```

第一條規則只改「在」這個字，所以就算「明天」是字典裡的詞，它也有效。

`enable` 底下那條，是四條會拿掉內容的規則之一。想事情時發出的聲音，有時會被寫成 `嗯，` 或 `哦。`。打開之後，整個分句只有這種聲音的就不寫；單獨說的 `嗯。` 會留著。因為 `喔喔喔，我懂了` 的 `喔喔喔` 也會一起拿掉，所以要你打開才會啟用：可以寫在這裡，也可以在設定裡打開「去掉『嗯、呃』和重複的詞」。拿掉了什麼，歷史記錄視窗都看得到。

設定裡的那個開關會一起打開另外三條；寫在檔案裡或用 `--enable-rule` 時，每條要各寫各的名字。`fillers.hesitation-inside` 拿掉句子中間的「嗯」和「呃」，像是 `做一個呃學英文的東西`。`fillers.repeated-word` 處理邊想邊說時重複的詞，只寫一次，像是 `就是就是就是`、`我我不知道`。`fillers.repeated-character` 處理重複的單字：`我會還還要` 寫成 `我會還要`，`自自己` 寫成 `自己`。這兩條都只認一份清單，清單裡是沒有人會故意說兩次的字詞，所以 `真的真的`、`討論討論` 和 `看看` 不會動；兩個詞剛好碰在一起，像 `演唱會會延期`，也不會動。

另一條要你打開才會啟用的是 `punctuation.final-full-stop`。有兩個引擎會在每段話的最後加上句號，所以分三次按鍵說完的一個想法，會變成三句。打開這條，每次聽寫最後面的句號就不寫；中間的句號、問號和驚嘆號照舊。設定裡用的是正面的說法，叫「句尾加句號」，預設是開的：**把那個開關關掉，就是啟用這條規則。** 開關開著時，引擎寫的句號會留下來，引擎沒寫的也不會補。

再來是 `numbers.spoken-digits`，設定裡叫「一串數字寫成阿拉伯數字」。一個數字一個數字念出來的代碼、年份或電話，預設的引擎會寫成國字，例如 `錯誤碼是二零零三三二九三九六`。打開之後，連續四個以上的這種數字就寫成阿拉伯數字：`錯誤碼是2003329396`。數量照聽到的寫（`二十三`、`三百五十`），三個以下（`一零一`）和小數（`三點一四一五九`）也一樣，字典裡的詞都不動。有哪個詞不想被寫成阿拉伯數字，加進字典就好。

還有一條從一開始就是開的。預設的引擎有時會把縮寫拆成一個一個字母，像是 `A P P`、`L L M`，`spacing.spelled-letters` 會把它們併起來。六個字母以上多半是兩個縮寫連在一起，看不出第一個在哪裡結束，所以不動。不想要這條的話，把它寫在 `disable:` 底下。

你自己的規則還可以把找到的字，一個一個換成各自的寫法，單靠 `replace` 做不到。這時改用 `translate`：

```yaml
rules:
  - id: personal.wide-figures
    match: { regex: "[０-９]+" }
    translate: { "０": "0", "１": "1", "２": "2" }   # 以此類推；沒列出來的字不動
```

兩個資料夾裡的檔案，存檔後下一句就生效，不用重開 app。不能用的檔案會整個略過，app 的選單和指令列都會寫出是哪一個，聽寫照常進行。字典裡寫了不存在的鍵也算，所以把鍵寫成 `not_preceded_by` 時你會看到提示，不會悄悄跳過：

```
warning: left out your own dictionary/machines.yaml: entry 1 under "machines" (三號機)
has the key "not_preceded_by", which is not one a dictionary entry has; did you mean
"notPrecededBy"?
```

`match` 是每一條各自設定的，沒有全域的門檻，這是量過之後決定的。先前做過一個用發音相似度配對的原型，拿真的會搞混的詞去評分：必須配到的詞裡，分數最低的是「奧拉馬」和「歐拉馬」，0.783；絕對不能配到的詞裡，分數最高的是「異鄉人」和「一箱人」，0.967。國語的同音字太多，沒有一個門檻能把兩邊分開。所以每一條自己宣告怎麼比對，完全相符的直接改，沒那麼確定的只列成建議，不會寫進你的文字。

## 測試

```bash
./Scripts/test.sh                                      # 全部
./Scripts/test.sh --filter DictionaryResolutionTests   # 只跑一個 suite
```

請用這個腳本，CI 跑的也是它。裝了 Xcode 時，它就等於 `swift test`。它是為了只有 Command Line Tools 的環境寫的：在那種環境反覆執行 `swift test`，有時會漏掉 Swift Testing 的巨集外掛，明明什麼都沒改，卻出現 `plugin for module 'TestingMacros' not found`。這時腳本會明確傳入 `-plugin-path`，讓每次執行都像第一次一樣乾淨。

驗收案例放在 `Tests/Fixtures/acceptance/`，是 YAML 資料，不寫在測試程式裡，所以加一個案例不必寫測試。每個會跑的案例還會再檢查兩件事：拿輸出再跑一次，結果不變；沒有多出你沒說過的內容。

## 其他文件

目前都只有英文。

- [PRODUCT.md](PRODUCT.md)：這是什麼產品、給誰用、它不做哪些事。
- [ARCHITECTURE.md](ARCHITECTURE.md)：處理流程、模組之間的界線，以及從研究過的專案學到什麼。
- [ROADMAP.md](ROADMAP.md)：依序排列的里程碑，每一個都能從頭跑到尾。
- [AGENTS.md](AGENTS.md)：貢獻者和 coding agent 不能違反的規則，附上理由。
- [docs/measurements.md](docs/measurements.md)：所有判斷的依據。裡面的每個數字都是在真的機器上跑出來的，失敗的結果也在裡面。
- [docs/backlog.md](docs/backlog.md)：待辦事項，依里程碑分組。

## 授權

MIT，見 [LICENSE](LICENSE)。

這個專案研究過其他聽寫和語音專案的架構、使用體驗和功能設計，沒有從任何一個複製程式碼，也沒有把不同專案的程式碼混在一起。所有相依套件都是 MIT 或 Apache-2.0 授權。
