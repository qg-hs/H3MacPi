#!/usr/bin/env python3
"""Q0b: what a small model writes when it is asked to help with a prompt -
the other use the same weights would have (the prompt helper). A quick
look, not a benchmark: seven fixed tasks, greedy decoding, one model per
run, through transformers.

    lang.py --model <folder> --name <label> [--device mps] [--tokens 320]

Writes $Q0_OUT/lang/<label>.json: per task the answer, the seconds and the
tokens written.
"""
import argparse
import json
import os
import time

import torch
from transformers import AutoModelForImageTextToText, AutoProcessor

OUT = os.environ.get("Q0_OUT", os.path.expanduser("~/H3MacPi-models/qwen35/q0"))
WRITER = ("You write prompts for a text-to-video model. Rewrite the user's request as one English "
          "paragraph of 60 to 100 words that describes the shot: subject, action, setting, camera, "
          "light and sound. Keep every detail the user gave and add none that contradicts it. "
          "Spoken lines stay in their original language, exactly as given, inside "
          "<d>[Language] ...</d>. Output only the paragraph.")
TASKS = [
    ("ja_to_en", WRITER, "雨后的小巷，撑红伞的女子慢慢走着。镜头从背后跟随。", []),
    ("short", WRITER, "A cat playing with a ball of yarn.", []),
    ("keep_details", WRITER, "傍晚的渔港。戴蓝帽子的老人从左向右走，手里提着黄色水桶。"
                             "背景里有三艘白船。镜头固定。无音乐。", []),
    ("keep_line", WRITER, "厨房里，奶奶把味噌汤盛进碗里，转身朝这边说"
                          "「小心烫」。", []),
    ("json", "Answer with one JSON object and nothing else. Keys: \"prompt\" (the user's request as an "
             "English description of the shot, under 60 words), \"seconds\" (integer length of the clip), "
             "\"has_dialogue\" (true or false), \"line\" (the spoken line exactly as given, or null).",
     "5秒的视频。厨房里，奶奶盛好味噌汤说「小心烫」。", []),
    ("kana", "Rewrite the following lines in pinyin, one per line, with no other explanation.",
     "小心烫\n今年的樱花开得晚\n末班车是十二点\n明天早上在车站等你", []),
    ("picture", "You describe reference pictures for a video prompt.",
     "Describe the person in Picture 1 and the person in Picture 2 in one English sentence each "
     "(age, clothing, setting). Start the sentences with \"Picture 1:\" and \"Picture 2:\".",
     ["fisher.png", "grandmother.png"]),
]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", required=True)
    parser.add_argument("--name", required=True)
    parser.add_argument("--device", default="mps")
    parser.add_argument("--tokens", type=int, default=320)
    parser.add_argument("--only")
    args = parser.parse_args()

    processor = AutoProcessor.from_pretrained(args.model)
    started = time.time()
    model = AutoModelForImageTextToText.from_pretrained(args.model, dtype=torch.bfloat16)
    model.to(args.device).eval()
    loaded = time.time() - started
    results = {"model": os.path.basename(args.model.rstrip("/")), "load_seconds": round(loaded, 1), "tasks": {}}
    for name, system, user, pictures in TASKS:
        if args.only and name not in args.only.split(","):
            continue
        content = [{"type": "image", "path": os.path.join(OUT, "inputs", picture)} for picture in pictures]
        content.append({"type": "text", "text": user})
        messages = [{"role": "system", "content": [{"type": "text", "text": system}]},
                    {"role": "user", "content": content}]
        try:
            inputs = processor.apply_chat_template(messages, tokenize=True, add_generation_prompt=True,
                                                   return_dict=True, return_tensors="pt", enable_thinking=False)
        except TypeError:
            inputs = processor.apply_chat_template(messages, tokenize=True, add_generation_prompt=True,
                                                   return_dict=True, return_tensors="pt")
        inputs = inputs.to(args.device)
        started = time.time()
        with torch.no_grad():
            out = model.generate(**inputs, max_new_tokens=args.tokens, do_sample=False)
        written = out[0][inputs["input_ids"].shape[1]:]
        answer = processor.decode(written, skip_special_tokens=True).strip()
        seconds = time.time() - started
        results["tasks"][name] = {"answer": answer, "seconds": round(seconds, 1), "tokens": int(len(written)),
                                  "input_tokens": int(inputs["input_ids"].shape[1])}
        print("== %s (%d tokens in %.1f s)\n%s\n" % (name, len(written), seconds, answer), flush=True)
    os.makedirs(os.path.join(OUT, "lang"), exist_ok=True)
    json.dump(results, open(os.path.join(OUT, "lang", args.name + ".json"), "w"), ensure_ascii=False, indent=1)


if __name__ == "__main__":
    main()
