#!/usr/bin/env python3
# -*- coding: utf-8 -*-

import os
import json
import requests
import base64
import time

SOUNDS_DIR = os.path.expanduser("~/squirrel-tts/korean-sounds")

# Naver TTS encoding
ENCODE_BEGIN = b'\xaeU\xae\xa1C\x9b,Uzd\xf8\xef'
ENCODE_END = b'"}'

def encode(text, pitch=0, speed=2, voice="kyuri"):
    params = 'pitch":{},"speaker":{},"speed":{},"text":"'.format(
        pitch,
        "\"{}\"".format(voice),
        speed
    ).encode('utf-8')
    s = ENCODE_BEGIN + params + text.encode('utf-8') + ENCODE_END
    return base64.b64encode(s)

def get_audio(text):
    try:
        encoded = encode(text)
        r = requests.post('https://papago.naver.com/apis/tts/makeID', {'data': encoded})
        tts_id = json.loads(r.text)['id']
        r = requests.get('https://papago.naver.com/apis/tts/{}'.format(tts_id))
        return r.content
    except Exception as e:
        print(f"Error getting audio for {text}: {e}")
        return None

def save_audio(char, speakable, filename):
    filepath = os.path.join(SOUNDS_DIR, filename)
    if os.path.exists(filepath):
        print(f"Skipping {char} ({filename}) - already exists")
        return True

    print(f"Generating {char} -> {speakable} ({filename})...")
    audio = get_audio(speakable)
    if audio:
        with open(filepath, 'wb') as f:
            f.write(audio)
        print(f"  Saved {filename}")
        time.sleep(0.5)  # Be nice to the API
        return True
    return False

# Jamo to speakable mapping and filename
jamo_list = [
    # Consonants (자음)
    ("ㄱ", "기역", "3131.mp3"),
    ("ㄴ", "니은", "3134.mp3"),
    ("ㄷ", "디귿", "3137.mp3"),
    ("ㄹ", "리을", "3139.mp3"),
    ("ㅁ", "미음", "3141.mp3"),
    ("ㅂ", "비읍", "3142.mp3"),
    ("ㅅ", "시옷", "3145.mp3"),
    ("ㅇ", "이응", "3147.mp3"),
    ("ㅈ", "지읒", "3148.mp3"),
    ("ㅊ", "치읓", "314A.mp3"),
    ("ㅋ", "키읔", "314B.mp3"),
    ("ㅌ", "티읕", "314C.mp3"),
    ("ㅍ", "피읖", "314D.mp3"),
    ("ㅎ", "히읗", "314E.mp3"),
    # Double consonants
    ("ㄲ", "쌍기역", "3132.mp3"),
    ("ㄸ", "쌍디귿", "3138.mp3"),
    ("ㅃ", "쌍비읍", "3143.mp3"),
    ("ㅆ", "쌍시옷", "3146.mp3"),
    ("ㅉ", "쌍지읒", "3149.mp3"),
    # Vowels (모음)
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

def main():
    os.makedirs(SOUNDS_DIR, exist_ok=True)

    print("Generating Korean Jamo pronunciation audio files...")
    print(f"Output directory: {SOUNDS_DIR}\n")

    success = 0
    for char, speakable, filename in jamo_list:
        if save_audio(char, speakable, filename):
            success += 1

    print(f"\nDone! Generated {success}/{len(jamo_list)} files.")

if __name__ == "__main__":
    main()
