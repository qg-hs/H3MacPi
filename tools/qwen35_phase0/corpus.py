#!/usr/bin/env python3
"""Prompts to fit a small text encoder on (plans/QWEN35_ENCODER_PLAN.md,
A.9): written from word lists with a fixed seed, in the shapes H3MacPi's
prompts take - the three-part description (with and without lines of
dialogue in <d>...</d>, English and Chinese, simplified and traditional),
plain English and plain Chinese.

    corpus.py <out dir> [count]

Writes <out dir>/<kind>_<number>.txt, one prompt each, and index.json
(name -> kind). The cases of cases.json are added as q0_<id>.txt (kind
"q0"): they are never fitted on, only measured.
"""
import json
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))

STYLES = ["Live-action, cinematic,", "Live-action,", "Live-action, documentary style,",
          "Anime style,", "3D animation,", "Stop-motion animation,", "Live-action, handheld,",
          "Black-and-white film,", "Watercolor animation,", "Live-action, natural light,"]
SHOTS = ["a medium shot frames", "a close-up shows", "a wide shot takes in", "a low-angle shot looks up at",
         "an over-the-shoulder shot follows", "a slow tracking shot follows", "a static shot holds on",
         "a high-angle shot looks down on", "a medium close-up frames", "a full shot shows"]
PEOPLE = [("a young baker", "she", "her"), ("an elderly fisherman", "he", "his"),
          ("a schoolgirl in a navy uniform", "she", "her"), ("a tired office worker", "he", "his"),
          ("a street musician with a worn guitar", "he", "his"), ("a nurse in pale blue scrubs", "she", "her"),
          ("a small boy in a yellow raincoat", "he", "his"), ("a potter with clay-stained hands", "she", "her"),
          ("a taxi driver in a white shirt", "he", "his"), ("a grandmother in a floral apron", "she", "her"),
          ("a mechanic in oil-stained overalls", "he", "his"), ("a florist arranging tulips", "she", "her"),
          ("a chef in a tall white hat", "he", "his"), ("a hiker with a red backpack", "she", "her"),
          ("a librarian with round glasses", "he", "his"), ("a dancer in a loose gray sweater", "she", "her"),
          ("a carpenter with a pencil behind one ear", "he", "his"), ("a painter in a paint-splattered smock", "she", "her"),
          ("a station attendant in a dark cap", "he", "his"), ("a barista with rolled-up sleeves", "she", "her"),
          ("a farmer in a straw hat", "he", "his"), ("a violinist in a black dress", "she", "her"),
          ("a courier on a folding bicycle", "he", "his"), ("a scientist in a white lab coat", "she", "her"),
          ("a boxer wrapping his hands", "he", "his"), ("a tea master in a plain kimono", "she", "her")]
THINGS = ["a tabby cat", "a Shiba Inu", "a red fox", "a paper lantern", "an old steam locomotive", "a wooden sailboat",
          "a crow on a power line", "a vending machine glowing at night", "a spinning pottery wheel", "a kettle on a gas stove",
          "a row of bicycles", "a koi pond", "a street tram", "a field of sunflowers", "a snow-covered pine",
          "a ceramic teapot", "a stack of old books", "a flock of pigeons", "a neon sign", "a small fishing boat"]
PLACES = ["in a warm, softly lit home kitchen", "on a rain-soaked city street at night", "in a quiet seaside village at dawn",
          "inside a crowded morning train", "in a sunlit pottery studio", "at a small harbor under gray clouds",
          "in a narrow alley lined with lanterns", "on a windy hilltop above the sea", "in a dim jazz bar",
          "at a mountain shrine in light snow", "in a school classroom after hours", "in a greenhouse full of ferns",
          "at a roadside noodle stall", "in a laundromat late at night", "on a wooden pier at sunset",
          "in a bamboo grove", "at a covered market", "in a repair garage", "on the roof of an apartment block",
          "in a hospital corridor", "beside a river in autumn", "in a bookshop with tall shelves",
          "at a bus stop in the rain", "in a field at harvest time", "in a small recording studio", "at a hot spring in winter"]
LOOKS = ["wearing a beige cardigan over a simple blouse", "in a heavy wool coat and a striped scarf",
         "with short dark hair tucked behind one ear", "with gray hair tied back", "wearing thick gloves and rubber boots",
         "in a faded denim jacket", "with a towel around the neck", "wearing a crisp white shirt with rolled sleeves",
         "in a long green raincoat", "with a silver watch on the left wrist", "wearing round wire glasses",
         "in a loose linen shirt", "with freckles and windblown hair", "wearing a dark apron dusted with flour"]
ACTIONS = ["pours hot tea into a small cup", "wipes the counter with a folded cloth", "ties a knot in a thick rope",
           "turns the pages of a notebook", "lifts a wooden crate onto a cart", "kneads a ball of dough",
           "opens a paper umbrella", "lights a candle with a long match", "tunes the strings of a guitar",
           "slices a ripe tomato", "waters a row of potted herbs", "pulls a tray of bread from the oven",
           "writes a few words on a postcard", "checks a pocket watch", "ladles soup into a lacquer bowl",
           "hangs a wet shirt on a line", "sharpens a kitchen knife", "feeds a handful of grain to the pigeons",
           "folds a paper crane", "fastens the buckle of a backpack", "sweeps fallen leaves into a pile",
           "stirs a pot with a wooden spoon", "locks the door of a small shop", "picks up a ringing telephone",
           "unrolls a large map on the table", "threads a needle"]
SECOND = ["then looks up and smiles", "then pauses and glances toward the window", "and sets it down carefully",
          "before turning toward the camera", "and nods slowly", "then steps back to look", "and takes a deep breath",
          "then wipes both hands on the apron", "and laughs quietly", "then walks out of frame to the left"]
CAMERA = ["The camera pushes in slowly", "The camera pans right at a steady pace", "The camera holds still",
          "The camera pulls back to reveal the room", "The camera tilts up with small amplitude",
          "The camera tracks alongside at walking speed", "The camera orbits a quarter turn", "The camera drifts left, handheld",
          "The camera cranes down toward the hands", "The camera follows from behind"]
LIGHT = ["as steam curls up in the warm light", "while rain streaks the glass behind", "as dust drifts through a shaft of sunlight",
         "under flickering fluorescent tubes", "as the last light fades outside", "while snow falls past the open door",
         "in the glow of a single hanging bulb", "as neon reflections ripple on the wet ground",
         "while leaves blow across the floor", "as morning fog lifts off the water"]
SOUNDS = ["A kettle hisses softly", "Rain drums on a tin roof", "Waves roll onto the shore", "A distant train rumbles past",
          "Cicadas buzz in the heat", "A clock ticks on the wall", "Footsteps echo on stone", "Wind rattles a loose shutter",
          "A radio plays faintly in another room", "Dishes clink in a sink", "A bicycle bell rings twice",
          "Charcoal crackles in a grill", "A crowd murmurs in the background", "Gulls cry overhead",
          "A sewing machine whirs", "Water drips into a bucket", "A dog barks far away", "Paper rustles"]
SOUNDS2 = ["beneath quiet room ambience", "over the low hum of traffic", "as a door creaks open", "and a chair scrapes on the floor",
           "while cups rattle on a tray", "under a steady breeze", "followed by a soft thud", "and the fabric of a sleeve brushes the table",
           "as a boat engine idles nearby", "while a faucet runs"]
MUSIC = ["N/A", "N/A", "N/A", "N/A", "A slow solo piano melody.", "Soft acoustic guitar, unhurried.",
         "A gentle string quartet.", "A quiet lo-fi beat."]
VOICES = ["with a soft, warm, slightly husky voice and an unhurried pace", "with a bright, clear voice and a quick pace",
          "with a deep, calm voice", "with a thin, shaky voice", "with a cheerful, loud voice",
          "with a low whisper", "with a gentle, even voice", "with a rough, gravelly voice and a slow pace"]
MANNER = ["says with a gentle smile", "says quietly", "calls out", "says, laughing", "mutters", "says firmly",
          "asks, tilting the head", "says without looking up", "announces", "replies after a pause"]
LINES_EN = ["Good morning! Your coffee is ready.", "Careful, it's still hot.", "I think the rain is finally stopping.",
            "Could you hand me that wrench?", "We should leave before it gets dark.", "This one took me three days to finish.",
            "I haven't seen you here in years.", "Hold the rope tight and don't let go.", "Dinner will be ready in ten minutes.",
            "Do you remember this song?", "Take the second street on the left.", "It was my grandfather's boat.",
            "Wait, you forgot your umbrella!", "Let's try that once more from the top.", "The last train leaves at midnight.",
            "Welcome, please come in.", "I'll be back before the snow melts.", "Listen. Can you hear the sea?",
            "Two tickets to the harbor, please.", "Thank you for coming all this way.", "Don't worry, I'll fix it by tomorrow.",
            "Look how much the garden has grown.", "Happy birthday, little one.", "No sugar for me, thanks.",
            "That's the best bread in the whole town.", "Are you sure this is the right road?"]
# (simplified, then traditional)
LINES_JA = [("小心烫", "小心燙"), ("早上好，今天来得真早", "早上好，今天來得真早"),
            ("雨停了就出门吧", "雨停了就出門吧"), ("快做好了", "快做好了"),
            ("请沿这条路一直走", "請沿這條路一直走"), ("好久不见，你还好吗？", "好久不見，你還好嗎？"),
            ("再喝一杯茶怎么样？", "再喝一杯茶怎麼樣？"), ("末班车是十二点", "末班車是十二點"),
            ("慢慢来就好，别掉了", "慢慢來就好，別掉了"), ("明天早上在车站等你", "明天早上在車站等你"),
            ("欢迎光临，请进", "歡迎光臨，請進"), ("听得见海的声音吗？", "聽得見海的聲音嗎？"),
            ("这是我祖父的船", "這是我祖父的船"), ("你忘了伞", "你忘了傘"),
            ("今年的樱花开得晚", "今年的櫻花開得晚"), ("谢谢，帮大忙了", "謝謝，幫大忙了"),
            ("晚饭再有十分钟就好了", "晚飯再有十分鐘就好了"), ("这首歌你还记得吗？", "這首歌你還記得嗎？"),
            ("好冷，能把窗关上吗？", "好冷，能把窗關上嗎？"), ("没问题，明天之前修好", "沒問題，明天之前修好"),
            ("生日快乐", "生日快樂"), ("请给我两张票", "請給我兩張票"),
            ("再来一次，从头开始吧", "再來一次，從頭開始吧"), ("院子里的花开得真好", "院子裡的花開得真好"),
            ("天黑之前回去吧", "天黑之前回去吧"), ("这么远过来，谢谢您", "這麼遠過來，謝謝您"),
            ("请不要放糖", "請不要放糖"), ("看，下雪了", "看，下雪了"),
            ("洗完手再吃", "洗完手再吃"), ("可以拍照吗？", "可以拍照嗎？")]
JA_WHO = ["撑红伞的女子", "戴草帽的少年", "穿白色围裙的老奶奶", "穿工作服的男子", "穿校服的高中生", "年老的渔夫",
          "戴眼镜的店主", "三花猫", "柴犬", "穿和服的女子", "骑自行车的邮递员", "抱着吉他的青年",
          "小女孩", "穿白大褂的研究员", "穿黑大衣的男人"]
JA_WHERE = ["雨后的巷子", "黄昏的商店街", "积雪的神社院内", "清晨的渔港", "满员的电车", "老咖啡馆",
            "竹林小径", "看得见海的山坡路", "夜晚的便利店门口", "水田的田埂", "河边的樱花道", "楼顶的晾衣场",
            "冒着热气的厨房", "车站站台", "沙滩"]
JA_DO = ["慢慢走去", "停下脚步仰望天空", "挥着手跑过来", "往茶杯里倒茶", "翻书的书页",
         "点亮灯笼", "晾着衣服", "对着镜头微笑", "望着窗外", "用菜刀切菜",
         "坐在长椅上打开便当", "用扫帚扫落叶", "在自动售货机买罐装咖啡", "拉起渔网", "用折纸折鹤"]
JA_CAM = ["镜头从后面跟随。", "镜头慢慢靠近。", "从低处向上仰拍。", "镜头固定，从远处拍摄。",
          "从侧面并排跟拍。", "手持镜头，微微晃动着靠近。", "从高处俯瞰，慢慢绕行。", "", "", ""]
JA_MOOD = ["柔和的晨光照射进来。", "路灯的光反射在湿润的地面上。", "远处传来电车的声音。", "风很大，树叶飞舞。",
           "热气缓缓升腾。", "蝉鸣声回荡。", "雪静静地下个不停。", "", "", ""]
EN_SHORT = ["{thing} in {place}.", "{who} {action} {where}.", "{who} {action}, {second}.",
            "A time-lapse of clouds over {thing}.", "{thing} at golden hour, shallow depth of field.",
            "{who}, {look}, {action} {where} {light}.", "Macro shot of {thing}, slow motion.",
            "{who} walks {where} while {sound}."]


def cap(text):
    return text[0].upper() + text[1:]


def lower(text):
    return text[0].lower() + text[1:]


def description(rng, line=None):
    who, pronoun, _ = rng.choice(PEOPLE)
    text = "[Shot 1] %s %s %s %s, %s. " % (rng.choice(STYLES), rng.choice(SHOTS), who, rng.choice(PLACES),
                                           rng.choice(LOOKS))
    if rng.random() < 0.5:
        text += "Nearby, %s sits in the background. " % rng.choice(THINGS)
    text += "%s %s %s. " % (cap(pronoun), rng.choice(ACTIONS), rng.choice(SECOND))
    text += "%s %s. " % (rng.choice(CAMERA), rng.choice(LIGHT))
    if line:
        speaker = "the %s" % who.split(" ", 1)[1].split(" with ")[0].split(" in ")[0]
        text += "%s %s (S1) %s: <d>%s</d> " % (cap(speaker), rng.choice(VOICES), rng.choice(MANNER), line)
        if rng.random() < 0.3:
            text += "After a moment, %s adds: <d>%s</d> " % (pronoun, rng.choice(
                ["[English] " + rng.choice(LINES_EN)] if line.startswith("[English]") else
                ["[Chinese] " + rng.choice(LINES_JA)[rng.randrange(2)]]))
    text += "%s %s." % (cap(pronoun), rng.choice(ACTIONS))
    sound = "%s %s. %s %s." % (rng.choice(SOUNDS), rng.choice(SOUNDS2), rng.choice(SOUNDS), rng.choice(SOUNDS2))
    return ("integrated_multimodal_description: %s\n\noverall_soundscape: %s\n\nnon_diegetic_music: %s"
            % (text, sound, rng.choice(MUSIC)))


def short_english(rng):
    who, _, _ = rng.choice(PEOPLE)
    return cap(rng.choice(EN_SHORT).format(
        thing=rng.choice(THINGS), place=rng.choice(PLACES)[3:], who=who, action=rng.choice(ACTIONS),
        where=rng.choice(PLACES), second=rng.choice(SECOND), look=rng.choice(LOOKS), light=rng.choice(LIGHT),
        sound=lower(rng.choice(SOUNDS))))


def japanese(rng, line=None):
    text = "%s，%s%s。" % (rng.choice(JA_WHERE), rng.choice(JA_WHO), rng.choice(JA_DO))
    text += rng.choice(JA_CAM) + rng.choice(JA_MOOD)
    if line:
        text += "%s说：<d>[Chinese] %s</d>" % (rng.choice(["那个人", "她", "他", "店主"]), line)
    return text


KINDS = [  # (kind, share, maker)
    ("en", 0.24, lambda rng: description(rng)),
    ("en_line", 0.18, lambda rng: description(rng, "[English] " + rng.choice(LINES_EN))),
    ("ja_line", 0.14, lambda rng: description(rng, "[Chinese] " + rng.choice(LINES_JA)[0])),
    ("kana_line", 0.10, lambda rng: description(rng, "[Chinese] " + rng.choice(LINES_JA)[1])),
    ("ja", 0.14, lambda rng: japanese(rng)),
    ("ja_ja_line", 0.08, lambda rng: japanese(rng, rng.choice(LINES_JA)[rng.randrange(2)])),
    ("short", 0.12, lambda rng: short_english(rng)),
]


def main():
    target = sys.argv[1]
    count = int(sys.argv[2]) if len(sys.argv) > 2 else 480
    os.makedirs(target, exist_ok=True)
    rng = random.Random(20261127)
    index, seen = {}, set()
    for kind, share, make in KINDS:
        number = 0
        while number < round(count * share):
            prompt = make(rng)
            if prompt in seen:
                continue
            seen.add(prompt)
            name = "%s_%04d" % (kind, number)
            open(os.path.join(target, name + ".txt"), "w", encoding="utf-8").write(prompt)
            index[name] = kind
            number += 1
    for case in json.load(open(os.path.join(HERE, "cases.json")))["cases"]:
        name = "q0_" + case["id"]
        open(os.path.join(target, name + ".txt"), "w", encoding="utf-8").write(case["prompt"])
        index[name] = "q0"
    json.dump(index, open(os.path.join(target, "index.json"), "w"), indent=1, sort_keys=True)
    kinds = sorted(set(index.values()))
    print(len(index), "prompts:", ", ".join("%s %d" % (kind, sum(1 for k in index.values() if k == kind))
                                           for kind in kinds))


if __name__ == "__main__":
    main()
