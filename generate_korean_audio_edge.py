#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# Generate Korean Jamo audio using Microsoft Edge TTS

import asyncio
import os
import edge_tts

SOUNDS_DIR = os.path.expanduser("~/squirrel-tts/korean-sounds")
VOICE = "ko-KR-SunHiNeural"  # Female Korean voice

# Jamo list: (character, pronunciation text, filename)
jamo_list = [
    # Consonants - use vowel "으" to make them pronounceable
    ("ㄱ", "그", "3131.mp3"),
    ("ㄴ", "느", "3134.mp3"),
    ("ㄷ", "드", "3137.mp3"),
    ("ㄹ", "르", "3139.mp3"),
    ("ㅁ", "므", "3141.mp3"),
    ("ㅂ", "브", "3142.mp3"),
    ("ㅅ", "스", "3145.mp3"),
    ("ㅇ", "응", "3147.mp3"),
    ("ㅈ", "즈", "3148.mp3"),
    ("ㅊ", "츠", "314A.mp3"),
    ("ㅋ", "크", "314B.mp3"),
    ("ㅌ", "트", "314C.mp3"),
    ("ㅍ", "프", "314D.mp3"),
    ("ㅎ", "흐", "314E.mp3"),
    # Double consonants
    ("ㄲ", "끄", "3132.mp3"),
    ("ㄸ", "뜨", "3138.mp3"),
    ("ㅃ", "쁘", "3143.mp3"),
    ("ㅆ", "쓰", "3146.mp3"),
    ("ㅉ", "쯔", "3149.mp3"),
    # Vowels
    ("ㅏ", "아", "314F.mp3"),
    ("ㅓ", "어", "3153.mp3"),
    ("ㅗ", "오", "3157.mp3"),
    ("ㅜ", "우", "315C.mp3"),
    ("ㅡ", "으", "3161.mp3"),
    ("ㅣ", "이", "3163.mp3"),
    ("ㅐ", "애", "3150.mp3"),
    ("ㅔ", "에", "3154.mp3"),
    ("ㅑ", "야", "3151.mp3"),
    ("ㅕ", "여", "3155.mp3"),
    ("ㅛ", "요", "315B.mp3"),
    ("ㅠ", "유", "315F.mp3"),
    ("ㅒ", "얘", "3152.mp3"),
    ("ㅖ", "예", "3156.mp3"),
    ("ㅘ", "와", "3158.mp3"),
    ("ㅙ", "왜", "3159.mp3"),
    ("ㅚ", "외", "315A.mp3"),
    ("ㅝ", "워", "315D.mp3"),
    ("ㅞ", "웨", "315E.mp3"),
    ("ㅟ", "위", "3160.mp3"),
    ("ㅢ", "의", "3162.mp3"),
]

async def generate_audio(text, filename):
    filepath = os.path.join(SOUNDS_DIR, filename)
    communicate = edge_tts.Communicate(text, VOICE)
    await communicate.save(filepath)
    print(f"Generated: {filename} ({text})")

async def main():
    os.makedirs(SOUNDS_DIR, exist_ok=True)

    # Remove old .aiff files
    for f in os.listdir(SOUNDS_DIR):
        if f.endswith('.aiff'):
            os.remove(os.path.join(SOUNDS_DIR, f))

    print(f"Generating Korean Jamo audio with Edge TTS ({VOICE})...")

    for char, text, filename in jamo_list:
        await generate_audio(text, filename)

    print(f"\nDone! Generated {len(jamo_list)} files in {SOUNDS_DIR}")

if __name__ == "__main__":
    asyncio.run(main())
