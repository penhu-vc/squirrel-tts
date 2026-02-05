#!/bin/bash
# Rebuild and install Squirrel with TTS
cd ~/squirrel-tts
echo "正在編譯 Squirrel..."
make 2>&1 | tail -5
if [ $? -eq 0 ]; then
    echo "編譯成功，正在安裝..."
    sudo cp -R build/Build/Products/Release/Squirrel.app /Library/Input\ Methods/
    echo "安裝完成！請重新啟動輸入法。"
    /Library/Input\ Methods/Squirrel.app/Contents/MacOS/Squirrel --reload
else
    echo "編譯失敗"
fi
