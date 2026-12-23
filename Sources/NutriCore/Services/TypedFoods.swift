import Foundation

/// The everyday foods `TypedMeal` knows by name, each tied to a USDA record carried in the app, with what one piece, a
/// cup and a usual serving weigh (typical household weights, as USDA lists them; easy to change when reviewing).
struct TypedFood: Sendable {
    let names: [String]
    let fdcId: Int
    /// What "some" or no amount at all means.
    let serving: Double
    /// "slice" → 28: units this food is counted in. The first is what a bare number counts ("2 eggs").
    let pieces: [(unit: String, grams: Double)]
    let cup: Double

    var name: String { names[0] }

    /// One line per food: names | USDA id | serving g | piece:g, … | cup g.
    static let all: [TypedFood] = table.split(separator: "\n").compactMap { line in
        let f = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard f.count == 5, let id = Int(f[1]), let serving = Double(f[2]) else { return nil }
        let pieces = f[3].split(separator: ",").compactMap { p -> (unit: String, grams: Double)? in
            let kv = p.split(separator: ":")
            guard kv.count == 2, let g = Double(kv[1]) else { return nil }
            return (kv[0].trimmingCharacters(in: .whitespaces), g)
        }
        return TypedFood(names: f[0].split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) },
                         fdcId: id, serving: serving, pieces: pieces, cup: Double(f[4]) ?? 0)
    }

    private static let table = """
    scrambled eggs;egg scrambled|172187|100|egg:50|220
    fried eggs;sunny side up egg|173423|92|egg:46|
    boiled eggs;hard boiled egg;soft boiled egg;egg|173424|100|egg:50|136
    omelet;omelette|172185|122|omelet:122|
    poached eggs|172186|100|egg:50|
    egg whites|172183|99|egg white:33|243
    toast;white toast|174925|50|slice:25|
    bread;white bread|325871|56|slice:28|
    whole wheat bread;wheat bread;brown bread;wholemeal bread|172688|64|slice:32|
    whole wheat toast;wheat toast;brown toast|172689|58|slice:29|
    sourdough;sourdough bread;sourdough toast;baguette;french bread;ciabatta|172675|64|slice:32|
    bagel|174899|98|bagel:98|
    english muffin|174994|57|muffin:57|
    croissant|174987|57|croissant:57|
    muffin;blueberry muffin|172765|113|muffin:113|
    pancakes;pancake|2708304|114|pancake:38|
    waffles;waffle|175039|75|waffle:75|
    french toast|2708335|130|slice:65|
    oatmeal;porridge;oats|2708380|240|bowl:240|240
    granola|171646|60||120
    cereal|2708481|40|bowl:40|32
    corn flakes;cornflakes|174648|35|bowl:35|28
    greek yogurt;greek yoghurt|171304|170|pot:170|245
    yogurt;yoghurt|171284|170|pot:170|245
    cheddar;cheese;cheddar cheese|328637|28|slice:21|113
    mozzarella|170845|28|slice:28|112
    feta;feta cheese|173420|28||150
    parmesan;parmesan cheese|171247|10||100
    cottage cheese|172179|113||226
    cream cheese|173418|29||232
    milk;whole milk|171265|244|glass:244|244
    2% milk;reduced fat milk;semi skimmed milk|2705386|244|glass:244|244
    skim milk;skimmed milk;nonfat milk|2705388|244|glass:244|244
    oat milk|2705412|244|glass:244|244
    almond milk|2705410|244|glass:244|244
    kefir|2705394|244|glass:244|244
    butter|173410|10|pat:5,stick:113|227
    olive oil;oil|171413|14||216
    mayo;mayonnaise|2710204|14|packet:12|220
    ketchup|2709733|17|packet:9|270
    mustard|172234|10|packet:5|250
    honey|169640|21||339
    maple syrup;syrup|169661|40||315
    jam;jelly|169641|20||320
    peanut butter|172470|32||258
    almond butter|2707533|32||250
    nutella;hazelnut spread|2710289|37||300
    almonds;almond|170567|28|almond:1.2|143
    walnuts;walnut|170187|28|walnut:4|100
    cashews;cashew|170162|28|cashew:1.6|137
    mixed nuts;nuts|2707504|28||137
    trail mix|2707574|40||150
    chia seeds;chia|170554|12||160
    flax seeds;flaxseed;flax|169414|10||150
    sunflower seeds|2707582|28||140
    chicken breast;chicken;grilled chicken|171477|120|breast:172|140
    chicken thigh|172388|110|thigh:110|140
    chicken wings;wings|173630|96|wing:32|
    chicken nuggets;nuggets|2706092|96|nugget:16|
    chicken tenders;chicken strips;chicken fingers|2706098|135|tender:45,strip:45|
    turkey breast|171496|100|slice:28|140
    turkey|2706104|85|slice:28|140
    ham|173864|56|slice:28|140
    bacon|167914|24|slice:8,strip:8,rasher:12|
    sausage;sausages|2706190|75|sausage:75,link:75,patty:35|
    steak;beef steak|2705823|225|steak:225|
    ribeye;ribeye steak|2705829|280|steak:280|
    ground beef;mince;minced beef;beef mince|172161|113||150
    beef|2705822|113|slice:28|140
    roast beef|2705847|85|slice:28|140
    brisket;beef brisket|2705851|113|slice:40|140
    beef liver;liver|168627|100|slice:81|
    lamb chop;lamb;lamb chops|2705906|100|chop:85|
    pork chop;pork chops;pork|2705866|140|chop:140|
    meatballs;meatball|171638|112|meatball:28|
    beef jerky;jerky|2705860|28|piece:20|
    hot dog;hotdog|2707056|100|hot dog:100|
    salmon|175168|150|fillet:170|
    tuna;canned tuna|334194|112|can:112|154
    shrimp;prawns;prawn|175180|85|shrimp:12,prawn:12|145
    cod|171956|140|fillet:180|
    sardines;sardine|175139|92|sardine:24,can:92,tin:92|
    tilapia|175177|110|fillet:110|
    fish;white fish|2706224|140|fillet:140|
    crab;crab meat|2706344|85||135
    lobster|2706349|140|tail:140|145
    oysters;oyster|2706351|84|oyster:14|
    mussels;mussel|2706350|85|mussel:10|150
    clams;clam|2706339|85|clam:10|150
    tofu|172475|126|block:350|250
    tempeh|174272|100||166
    edamame|2707436|78||155
    rice;white rice;jasmine rice;basmati rice|168878|158|bowl:237|158
    brown rice|169704|195|bowl:290|195
    quinoa|168917|185|bowl:278|185
    pasta;spaghetti;noodles;penne;macaroni|169737|200|bowl:280|140
    couscous|169700|157|bowl:235|157
    egg noodles|169732|160|bowl:240|160
    baked potato;potato;potatoes;jacket potato|170033|173|potato:173|
    mashed potatoes;mashed potato;mash|170493|210||210
    french fries;fries|170698|117|small:71,medium:117,large:154|
    roasted potatoes;roast potatoes|2709402|150|potato:85|150
    hash browns;hash brown|2709477|110|patty:53|156
    sweet potato;sweet potatoes;yam|2709698|130|potato:130|200
    black beans;beans|173735|130||172
    kidney beans|175194|130||177
    baked beans|173731|130||254
    chickpeas;garbanzo beans|2707414|120||160
    lentils|172421|150||198
    hummus|174289|30||246
    broccoli|169967|90|floret:15,spear:37|156
    carrots;carrot|170393|80|carrot:61|128
    spinach|168462|60|handful:30|30
    lettuce;salad greens;greens|169247|45|leaf:8,handful:30|47
    tomatoes;tomato;cherry tomatoes|170457|123|tomato:123,slice:20|180
    cucumber|168409|100|cucumber:300,slice:7|104
    onion;onions|170000|40|onion:110,slice:14|160
    bell pepper;peppers;red pepper;green pepper|170108|75|pepper:119|149
    mushrooms;mushroom|169251|70|mushroom:18|70
    corn;sweetcorn;corn on the cob|169999|90|ear:90,cob:90|145
    peas|170420|80||160
    green beans|2709855|100||125
    avocado|171705|100|avocado:150,slice:15|150
    asparagus|168390|90|spear:16|134
    kale|168421|60|handful:20|21
    cabbage|169975|75||89
    cauliflower|2709899|100|floret:13|124
    zucchini;courgette|169292|100|zucchini:196|124
    eggplant;aubergine|2709930|99|eggplant:458|99
    brussels sprouts;brussel sprouts|2709883|88|sprout:20|156
    celery|169988|40|stalk:40,stick:17|101
    beets;beetroot|169146|85|beet:82|136
    butternut squash;squash|169296|140||205
    mixed vegetables;vegetables;veggies;veg|2710015|140||160
    coleslaw;slaw|2709815|100||150
    side salad;salad;green salad;garden salad|2709822|150|bowl:200|75
    caesar salad|2709591|200|bowl:250|110
    potato salad|169269|150||250
    greek salad|2709830|200|bowl:250|130
    stir fried vegetables;stir fry vegetables;veggie stir fry|2710036|200||190
    apple;apples|2709215|182|apple:182,slice:20|110
    banana;bananas|173944|118|banana:118|150
    orange;oranges|2709171|140|orange:140|180
    strawberries;strawberry|167762|144|strawberry:12,handful:60|152
    blueberries;blueberry;berries|171711|74|blueberry:1.4,handful:50|148
    raspberries;raspberry|167755|62|raspberry:4,handful:40|123
    grapes;grape|2709237|92|grape:5,handful:60,bunch:200|151
    mango|169910|165|mango:200|165
    pineapple|169124|165|slice:84,ring:84|165
    watermelon|167765|280|wedge:286,slice:280|152
    pear|169118|178|pear:178|140
    peach|169928|150|peach:150|154
    kiwi;kiwifruit|168153|69|kiwi:69|180
    cherries;cherry|171719|100|cherry:8|138
    plum;plums|169949|66|plum:66|165
    grapefruit|2709165|123|grapefruit:246|230
    raisins|2709212|40|box:43|145
    dates;medjool dates;date|168191|48|date:24|147
    applesauce;apple sauce|2709216|122||244
    dried cranberries;cranberries|2709202|40||120
    orange juice;oj|2709186|248|glass:248|248
    apple juice|173933|248|glass:248|248
    coffee;black coffee;americano;espresso;iced coffee|2710375|240|mug:300,shot:30|240
    latte;iced latte;flat white|2710386|360||240
    cappuccino|2710472|240||240
    mocha|2710410|360||240
    tea;black tea;iced tea|173227|240|mug:300|240
    green tea;matcha tea|2710490|240|mug:300|240
    coke;cola;soda;pepsi;sprite|2710541|368|can:368,bottle:500|246
    diet coke;diet soda;coke zero;diet pepsi|2710542|355|can:355,bottle:500|237
    beer|168746|356|beer:356,can:356,bottle:356,pint:473|237
    red wine;wine|173190|147|glass:147|236
    white wine|174837|147|glass:147|236
    smoothie;fruit smoothie|2705513|350|glass:350|240
    whey protein;protein powder;whey;protein shake|173180|30|scoop:30,shake:30|
    milkshake|170884|300|milkshake:300|227
    hot chocolate;cocoa|2705472|250|mug:300|250
    sports drink;gatorade|2710769|360|bottle:591|240
    energy drink;red bull|2710756|250|can:250|240
    lemonade|2710570|248|glass:248|248
    kombucha|2710509|240|bottle:480|240
    water;sparkling water;glass of water|2710707|240|glass:240,bottle:500|240
    pizza;cheese pizza;margherita pizza|2708616|214|slice:107,pizza:856|
    pepperoni pizza|2708640|222|slice:111,pizza:888|
    burger;hamburger;beef burger|2706920|215|burger:215|
    cheeseburger|2706888|230|burger:230|
    chicken burrito|2708546|350|burrito:350|
    burrito;beef burrito|2708537|350|burrito:350|
    bean burrito|2708548|300|burrito:300|
    breakfast burrito|170787|250|burrito:250|
    burrito bowl|2708555|450|bowl:450|
    chicken burrito bowl|2708560|450|bowl:450|
    tacos;taco;beef taco|2708514|204|taco:102|
    quesadilla;cheese quesadilla|2708590|180|quesadilla:180|
    nachos|2708576|250||
    enchiladas;enchilada|2708565|320|enchilada:160|
    tamales;tamale|2708570|280|tamale:140|
    fajitas;fajita|2708603|280|fajita:140|
    ham sandwich;ham and cheese sandwich|2706965|155|sandwich:155|
    turkey sandwich;sandwich|2706985|200|sandwich:200|
    chicken sandwich|2707000|200|sandwich:200|
    chicken salad sandwich|2706990|190|sandwich:190|
    tuna sandwich;tuna salad sandwich|2707034|190|sandwich:190|
    grilled cheese;grilled cheese sandwich;cheese toastie|2705801|120|sandwich:120|
    peanut butter sandwich|2707549|95|sandwich:95|
    peanut butter and jelly sandwich;pb&j;pbj;peanut butter and jelly|2707554|115|sandwich:115|
    egg sandwich;breakfast sandwich;egg mcmuffin|2707323|150|sandwich:150|
    bacon egg and cheese;bacon egg and cheese sandwich;bacon egg and cheese biscuit|172029|144|sandwich:144,biscuit:144|
    marinara;marinara sauce;pasta sauce;spaghetti sauce|171192|125||257
    sushi|2708959|210|piece:30|
    sushi roll;california roll;maki|2708963|200|roll:200,piece:27|
    ramen|2709153|500|bowl:500|240
    pho|2707124|600|bowl:600|240
    pad thai|2708804|330|plate:400|200
    fried rice|2708952|250|bowl:300|198
    chicken fried rice|2708953|250|bowl:300|198
    chicken curry;curry|2706437|300|bowl:350|235
    beef stew;stew|2706592|350|bowl:350|252
    chili;chilli;chili con carne|172097|350|bowl:350|250
    mac and cheese;macaroni and cheese;mac & cheese;mac n cheese|173342|240|bowl:300|225
    lasagna;lasagne|2708750|280|slice:280,piece:280|
    spaghetti with meat sauce;spaghetti bolognese;pasta bolognese;bolognese|168085|350|bowl:350,plate:400|248
    spaghetti and meatballs;spaghetti with meatballs|169845|350|bowl:350,plate:400|248
    chicken alfredo;fettuccine alfredo;alfredo;carbonara|2708856|320|bowl:350|230
    shepherd's pie;shepherds pie;cottage pie|2706594|350||
    quiche|2708731|180|slice:180|
    orange chicken|2706443|250||190
    general tso chicken;general tso's chicken|2706794|250||190
    chicken parmesan;chicken parm|168062|250||
    dumplings;potstickers;gyoza;dumpling|2708705|132|dumpling:22,piece:22|
    egg rolls;egg roll;spring rolls;spring roll|2708701|89|roll:89|
    falafel|172455|68|piece:17,ball:17|
    gyro;kebab;doner kebab;shawarma|2706962|300|gyro:300|
    paella|2706723|300||240
    ravioli|2708760|250|piece:16|240
    gnocchi|2708722|200||188
    chicken noodle soup;chicken soup;soup|2709149|300|bowl:350|240
    tomato soup|2709757|300|bowl:350|240
    vegetable soup|2710113|300|bowl:350|240
    lentil soup|2707462|300|bowl:350|240
    miso soup|2707455|240|bowl:240|240
    bone broth;broth;stock|174536|240|bowl:300,mug:300|240
    naan|2707613|90|naan:90,piece:90|
    flour tortilla;tortilla;wrap|2707824|49|tortilla:49|
    corn tortilla|2707823|52|tortilla:26|
    pita;pita bread|174915|60|pita:60|
    bun;burger bun;roll;bread roll|2707657|52|bun:52,roll:52|
    garlic bread|2707626|80|slice:40|
    biscuit|2707801|60|biscuit:60|
    breadsticks;breadstick|2707689|50|breadstick:50|
    rice cakes;rice cake|2708162|18|cake:9|
    popcorn|2708216|24|bag:85|8
    potato chips;crisps;chips|2709421|28|bag:28,chip:2|
    tortilla chips|2708202|28|chip:2.4|
    pretzels;pretzel|2708247|28||45
    crackers;cracker|2708132|28|cracker:4|
    dark chocolate;chocolate|170273|28|square:10,bar:100|
    cookies;cookie;chocolate chip cookie|2707909|30|cookie:30|
    brownie;brownies|2707904|60|brownie:60|
    cake;slice of cake|2707853|100|slice:100|
    cheesecake|2707861|125|slice:125|
    ice cream|2705630|100|scoop:66|132
    doughnut;donut;donuts|2708062|65|doughnut:65,donut:65|
    apple pie;pie|2707995|140|slice:140|
    granola bar;cereal bar|2708101|35|bar:35|
    protein bar|173158|60|bar:60|
    salsa|2709736|32||260
    guacamole;guac|2709307|60||230
    sour cream|2705614|24||230
    soy sauce|2707442|16|packet:9|255
    ranch;ranch dressing|2710212|30||245
    salad dressing;dressing|2710195|30||250
    vinaigrette;balsamic dressing|171417|30||250
    gravy|2707149|60||233
    bbq sauce;barbecue sauce|2709750|34||280
    pesto|2710175|30||240
    heavy cream;cream|170859|30||238
    half and half;half & half|171255|30||242
    sugar|2710258|8|packet:4,cube:4|200
    olives;olive|2710088|30|olive:4|135
    pickles;pickle|2710097|35|pickle:65,slice:7|143
    sauerkraut|2709982|75||142
    kimchi|2710077|75||150
    onion rings|2710055|80|ring:10|
    """
}
