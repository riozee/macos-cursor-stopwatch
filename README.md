# Cursor Stopwatch for macOS

普通のタイマーは場所が固定で簡単に忘れちゃう\
すると、集中しすぎて数時間が溶けてしまう「時間盲」。。。

このシンプルなツールはシンプルにカーソルを追従し続けるストップウォッチです。\
30分になると進捗バーが満タンになって、色が赤くなります。

## お試し

```sh
swift CursorStopwatch.swift
```

## ブート後起動させるには。。。

まず、コンパイル

```sh
swiftc CursorStopwatch.swift -o CursorStopwatch
```

次、どこかに移動またはコピー

```sh
sudo mv CursorStopwatch /usr/local/bin/
```

最後に、plistを作って、登録する

```sh
nano ~/Library/LaunchAgents/com.user.cursorstopwatch.plist
```

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.user.cursorstopwatch</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/local/bin/CursorStopwatch</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
</dict>
</plist>
```

```sh
launchctl load ~/Library/LaunchAgents/com.user.cursorstopwatch.plist
```

完全に停止させるには、

```sh
launchctl unload ~/Library/LaunchAgents/com.user.cursorstopwatch.plist
```
