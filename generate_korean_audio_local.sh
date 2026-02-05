#!/bin/bash
# Generate Korean Jamo audio files using macOS TTS

SOUNDS_DIR=~/squirrel-tts/korean-sounds
mkdir -p "$SOUNDS_DIR"

echo "Generating Korean Jamo audio files..."

# Consonants - using their name pronunciation
say -v Yuna -o "$SOUNDS_DIR/3131.aiff" "기역"  # ㄱ
say -v Yuna -o "$SOUNDS_DIR/3134.aiff" "니은"  # ㄴ
say -v Yuna -o "$SOUNDS_DIR/3137.aiff" "디귿"  # ㄷ
say -v Yuna -o "$SOUNDS_DIR/3139.aiff" "리을"  # ㄹ
say -v Yuna -o "$SOUNDS_DIR/3141.aiff" "미음"  # ㅁ
say -v Yuna -o "$SOUNDS_DIR/3142.aiff" "비읍"  # ㅂ
say -v Yuna -o "$SOUNDS_DIR/3145.aiff" "시옷"  # ㅅ
say -v Yuna -o "$SOUNDS_DIR/3147.aiff" "이응"  # ㅇ
say -v Yuna -o "$SOUNDS_DIR/3148.aiff" "지읒"  # ㅈ
say -v Yuna -o "$SOUNDS_DIR/314A.aiff" "치읓"  # ㅊ
say -v Yuna -o "$SOUNDS_DIR/314B.aiff" "키읔"  # ㅋ
say -v Yuna -o "$SOUNDS_DIR/314C.aiff" "티읕"  # ㅌ
say -v Yuna -o "$SOUNDS_DIR/314D.aiff" "피읖"  # ㅍ
say -v Yuna -o "$SOUNDS_DIR/314E.aiff" "히읗"  # ㅎ

# Double consonants
say -v Yuna -o "$SOUNDS_DIR/3132.aiff" "쌍기역"  # ㄲ
say -v Yuna -o "$SOUNDS_DIR/3138.aiff" "쌍디귿"  # ㄸ
say -v Yuna -o "$SOUNDS_DIR/3143.aiff" "쌍비읍"  # ㅃ
say -v Yuna -o "$SOUNDS_DIR/3146.aiff" "쌍시옷"  # ㅆ
say -v Yuna -o "$SOUNDS_DIR/3149.aiff" "쌍지읒"  # ㅉ

# Vowels - simple sound
say -v Yuna -o "$SOUNDS_DIR/314F.aiff" "아"  # ㅏ
say -v Yuna -o "$SOUNDS_DIR/3153.aiff" "어"  # ㅓ
say -v Yuna -o "$SOUNDS_DIR/3157.aiff" "오"  # ㅗ
say -v Yuna -o "$SOUNDS_DIR/315C.aiff" "우"  # ㅜ
say -v Yuna -o "$SOUNDS_DIR/3161.aiff" "으"  # ㅡ
say -v Yuna -o "$SOUNDS_DIR/3163.aiff" "이"  # ㅣ
say -v Yuna -o "$SOUNDS_DIR/3150.aiff" "애"  # ㅐ
say -v Yuna -o "$SOUNDS_DIR/3154.aiff" "에"  # ㅔ
say -v Yuna -o "$SOUNDS_DIR/3151.aiff" "야"  # ㅑ
say -v Yuna -o "$SOUNDS_DIR/3155.aiff" "여"  # ㅕ
say -v Yuna -o "$SOUNDS_DIR/315B.aiff" "요"  # ㅛ
say -v Yuna -o "$SOUNDS_DIR/315F.aiff" "유"  # ㅠ
say -v Yuna -o "$SOUNDS_DIR/3152.aiff" "얘"  # ㅒ
say -v Yuna -o "$SOUNDS_DIR/3156.aiff" "예"  # ㅖ
say -v Yuna -o "$SOUNDS_DIR/3158.aiff" "와"  # ㅘ
say -v Yuna -o "$SOUNDS_DIR/3159.aiff" "왜"  # ㅙ
say -v Yuna -o "$SOUNDS_DIR/315A.aiff" "외"  # ㅚ
say -v Yuna -o "$SOUNDS_DIR/315D.aiff" "워"  # ㅝ
say -v Yuna -o "$SOUNDS_DIR/315E.aiff" "웨"  # ㅞ
say -v Yuna -o "$SOUNDS_DIR/3160.aiff" "위"  # ㅟ
say -v Yuna -o "$SOUNDS_DIR/3162.aiff" "의"  # ㅢ

# Combining Jamo (U+1100-U+11FF) - map to same files
# These will use the same audio as compatibility jamo

echo "Done! Generated audio files in $SOUNDS_DIR"
ls -la "$SOUNDS_DIR"
