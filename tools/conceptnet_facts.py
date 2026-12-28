"""Writes facts.txt: what each pictured thing does, is used for and is found with, from ConceptNet.

    python tools/conceptnet_facts.py conceptnet-assertions-5.7.0.csv.gz

"cat thing that sticks to the fridge" should find the magnet cat and "cat pounding nails"
the hammer cat. Nobody draws a fridge or a nail in those pictures, but ConceptNet
(https://conceptnet.io) holds such facts by the thousand, as people gave them: "magnet
AtLocation fridge", "hammer UsedFor pounding nails". This takes the facts about each thing a
cat image is made with and writes their words out, one line per image, for build_index.py
to count like the words of associations.txt.

ConceptNet 5.7 is under CC BY-SA 4.0, so facts.txt is too
(app/src/main/assets/CONCEPTNET-LICENSE.txt). Get the assertions (500 MB) from
https://github.com/commonsense/conceptnet5/wiki/Downloads. Delete facts.txt to do without.
"""
import gzip
import json
import sys
from collections import Counter
from pathlib import Path

HERE = Path(__file__).parent
OUT = HERE / "facts.txt"
COMMON = HERE / "common.txt"
MOST = 8  # a word said of more things than this says little about any one of them
WORDS = 20  # per image, the surest first
AGREE = 2  # a fact counts when two people have said it, or a dictionary has

# What ConceptNet calls the thing each image is made with. An image left out has no thing in
# it that facts would help with (a face, a sign), or one whose name means too much else: the
# facts about a "bat" are mostly about baseball, and about "glasses" half about drinking.
THINGS = """
magic_wand: magic_wand wand
last_quarter_moon_with_face: moon
sun_with_face: sun
face_with_cowboy_hat: cowboy_hat cowboy
sunglasses: sunglasses
nerd_face: eyeglasses spectacles
face_with_monocle: monocle
clown_face: clown
ghost: ghost
alien: alien extraterrestrial
robot_face: robot
jack_o_lantern: jack_o_lantern pumpkin
skull: skull
eyes: eye
mushroom: mushroom
fire: fire
star: star
star2: star
boom: explosion
bubbles: bubble soap_bubble
hole: hole
confetti_ball: confetti
love_letter: love_letter
footprints: footprint
microbe: germ bacteria microbe
facepunch: fist
muscle: biceps
hotsprings: hot_spring
parachute: parachute
bouquet: bouquet
rose: rose
hibiscus: hibiscus
tulip: tulip
cherry_blossom: cherry_blossom
seedling: seedling sprout
cactus: cactus
evergreen_tree: pine_tree pine evergreen christmas_tree
mountain: mountain
wood: wood log firewood
rock: rock stone
snowman_without_snow: snowman
ocean: ocean sea
wind_blowing_face: wind
cyclone: hurricane cyclone
tornado: tornado
volcano: volcano
sunrise_over_mountains: sunrise
cloud: cloud
rain_cloud: rain
lightning: lightning
umbrella: umbrella
rainbow: rainbow
milky_way: galaxy milky_way
earth_africa: earth globe planet
monkey_face: monkey
lion_face: lion
tiger: tiger
dog: dog
wolf: wolf
bear: bear
koala: koala
panda_face: panda
mouse: mouse
rabbit: rabbit bunny
fox_face: fox
raccoon: raccoon
cow: cow
pig: pig
unicorn_face: unicorn
dragon: dragon
turtle: turtle tortoise
snake: snake
frog: frog
poodle: poodle
racehorse: horse
goat: goat
deer: deer
llama: llama
sloth: sloth
hedgehog: hedgehog
owl: owl
bird: bird
chicken: chicken hen rooster
goose: goose
dove_of_peace: dove
flamingo: flamingo
penguin: penguin
shark: shark
whale: whale
fish: fish
crab: crab
octopus: octopus
scorpion: scorpion
spider: spider
snail: snail
cockroach: cockroach
bee: bee
ladybug: ladybug
butterfly: butterfly
strawberry: strawberry
cherries: cherry
watermelon: watermelon
tangerine: tangerine orange
mango: mango
pineapple: pineapple
banana: banana
lemon: lemon
tomato: tomato
hot_pepper: chili chili_pepper hot_pepper
carrot: carrot
pea_pod: pea
avocado: avocado
bread: bread loaf
fried_egg: egg fried_egg
cheese_wedge: cheese
poultry_leg: drumstick chicken_leg
pizza: pizza
hotdog: hot_dog hotdog
spaghetti: spaghetti pasta
fortune_cookie: fortune_cookie
birthday: birthday_cake cake
cupcake: cupcake
candy: candy
ice_cube: ice_cube ice
beverage_box: juice juice_box
coffee: coffee
knife_fork_plate: fork knife plate
octagonal_sign: stop_sign
rotating_light: siren
fuelpump: gas_pump gas_station
vertical_traffic_light: traffic_light stoplight
truck: truck lorry
tractor: tractor
taxi: taxi cab
steam_locomotive: train locomotive
flying_saucer: ufo flying_saucer
rocket: rocket
airplane: airplane plane
roller_coaster: roller_coaster
carousel_horse: carousel merry_go_round
house: house home
city_sunrise: city skyscraper
luggage: luggage suitcase
balloon: balloon
gift: gift
fireworks: fireworks firework
mirror_ball: disco_ball disco
first_place_medal: medal gold_medal
trophy: trophy
soccer: soccer soccer_ball
baseball: baseball
softball: softball
basketball: basketball
volleyball: volleyball
football: football american_football
tennis: tennis tennis_ball
ski: ski skiing
ice_skate: ice_skate ice_skating
ballet_shoes: ballet
dart: dart darts dartboard
fishing_pole_and_fish: fishing_rod fishing_pole fishing
martial_arts_uniform: karate judo
boxing_glove: boxing_glove boxing
bowling: bowling bowling_ball
chess_pawn: chess
jigsaw: jigsaw_puzzle puzzle
game_die: dice
slot_machine: slot_machine
camera: camera
frame_with_picture: picture_frame painting
art: paint palette
lower_left_crayon: crayon
microphone: microphone
headphones: headphones
film_frames: film movie
clapper: clapperboard
admission_tickets: ticket
iphone: phone telephone cell_phone mobile_phone
pager: pager
fax: fax_machine fax
battery: battery
floppy_disk: floppy_disk
computer: computer laptop
printer: printer
money_with_wings: money
scales: scales
bulb: light_bulb lightbulb
shirt: shirt t_shirt
mortar_board: mortarboard graduation
crown: crown
gem: gem diamond jewel
high_heel: high_heel high_heels
athletic_shoe: shoe sneaker running_shoe
test_tube: test_tube
stethoscope: stethoscope
dna: dna
microscope: microscope
magnet: magnet
hammer_and_wrench: hammer wrench
gear: gear
chains: chain
linked_paperclips: paperclip paper_clip
wastebasket: wastebasket trash_can garbage_can dustbin
pencil2: pencil
books: book
newspaper: newspaper
scissors: scissors
package: package parcel
ballot_box_with_ballot: ballot ballot_box
watch: watch wristwatch
alarm_clock: alarm_clock
bell: bell
mag_right: magnifying_glass
crystal_ball: crystal_ball
amphora: vase urn
mouse_trap: mousetrap mouse_trap
lock: lock padlock
"""

# thing -> other: what it does, what it is for and made of, and where it is found.
FROM = {"UsedFor", "CapableOf", "HasA", "HasProperty", "ReceivesAction", "MadeOf", "CreatedBy", "Causes",
        "AtLocation", "LocatedNear"}
# other -> thing: who wants it. (Not its parts: the picture shows those, and ConceptNet's come
# from a dictionary that knows a shoe has a tongue, a throat, a collar and a saddle.)
TO = {"Desires"}
# Words that say nothing: the little words, and the ones facts are padded with.
EMPTY = set("""
a an the and or of to in on at by for with from into onto over under up down out off as is are
was be been being it its this that these those there here not no if then than so very too can
could would should will may might must do does did done have has had having get gets got getting
go goes going gone come comes coming make makes made making take takes taking put puts putting
use uses used using you your yours they them their he she his her we our us me my i one ones two
some any all each every many much more most other others another such same kind kinds type types
sort sorts thing things something anything someone anyone somebody people person persons man
when where what which who whom whose why how also often usually sometimes always never only just
both either while because about around through during before after between against without
within like likes liked want wants wanted need needs needed way ways lot lots part parts place
places time times good bad big large small little new old able sure own keep keeps let lets
found find finds called say says said see seen look looks different certain several few
eat eats eating drink drinks drinking play plays playing fun live lives living kill hurt run move
work human humans body hold holding keeping help cause become
""".split())


def facts(path):
    """Every English fact as (relation, start, end, weight)."""
    with gzip.open(path, "rt", encoding="utf-8", errors="replace") as src:
        for line in src:
            parts = line.rstrip("\n").split("\t")
            if len(parts) != 5 or not (parts[2].startswith("/c/en/") and parts[3].startswith("/c/en/")):
                continue
            try:
                weight = float(json.loads(parts[4]).get("weight", 1.0))
            except (ValueError, AttributeError):
                continue
            yield parts[1].rsplit("/", 1)[-1], parts[2].split("/")[3], parts[3].split("/")[3], weight


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    nodes = {}  # what ConceptNet calls it -> the images made with it
    for line in THINGS.strip().splitlines():
        name, _, called = line.partition(":")
        for node in called.split():
            nodes.setdefault(node, []).append(name.strip())
    common = {w for line in COMMON.read_text(encoding="utf-8").splitlines()
              if not line.startswith("#") for w in line.split()}
    said = {}  # image -> word -> how sure
    for rel, start, end, weight in facts(Path(sys.argv[1])):
        if weight < AGREE:  # one person will say anything: "a raccoon can ride a bicycle badly"
            continue
        if rel in FROM and start in nodes:
            thing, other = start, end
        elif rel in TO and end in nodes:
            thing, other = end, start
        else:
            continue
        for name in nodes[thing]:
            for w in other.split("_"):
                if w in common and len(w) > 2 and w not in EMPTY and w not in thing.split("_"):
                    said.setdefault(name, Counter())[w] += weight
    spread = Counter(w for words in said.values() for w in words)
    with OUT.open("w", encoding="utf-8", newline="\n") as out:
        out.write("# Written by conceptnet_facts.py: what each pictured thing does, is used for and is found\n"
                  "# with, from ConceptNet 5.7 (https://conceptnet.io), which is under CC BY-SA 4.0 and so is\n"
                  "# this file. Do not edit by hand; put your own words in associations.txt.\n")
        for name in dict.fromkeys(n for names in nodes.values() for n in names):
            words = [w for w, _ in said.get(name, Counter()).most_common() if spread[w] <= MOST][:WORDS]
            if words:
                out.write(f"cat + {name}: {' '.join(words)}\n")
    print(f"{OUT.name}: facts for {len(said)} of {len({n for names in nodes.values() for n in names})} images")


main()
