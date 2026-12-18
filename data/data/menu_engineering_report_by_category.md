# Menu engineering by category (POC `item_report_lines` + `dish_cost`)

**Period:** 2026-09-25 through 2026-12-06 · **Channels:** all areas (Dine-in, Swiggy, Zomato)

**Method** (see `data/restaurant_menu_engineering.md`):
- **Popularity:** units sold (`sum_qty`) vs **median qty within the same POS category**.
- **Contribution margin:** avg revenue per unit minus `dish_cost` vs **median CM within category**.
- **Star** = high qty & high CM · **Plowhorse** = high qty & low CM · **Puzzle** = low qty & high CM · **Dog** = low qty & low CM

---

## Category overview

| Category | Items | Star | Plowhorse | Puzzle | Dog |
|---|---:|---:|---:|---:|---:|
| Noodles & Fried Rice | 36 | 3 | 16 | 15 | 2 |
| Breads / Dal / Rice | 25 | 6 | 7 | 7 | 5 |
| Pasta & Pizzas | 22 | 6 | 5 | 5 | 6 |
| Paneer Main course | 20 | 5 | 6 | 5 | 4 |
| Veg Main Course | 17 | 4 | 5 | 5 | 3 |
| Salad - Papad - Raita | 16 | 3 | 5 | 5 | 3 |
| Starters | 16 | 4 | 4 | 4 | 4 |
| Drinks ( Beverages ) | 15 | 3 | 5 | 5 | 2 |
| Burgers & Sandwiches | 13 | 2 | 5 | 5 | 1 |
| Shakes & Desserts | 13 | 3 | 4 | 4 | 2 |
| North Indian (Chole Bhature & Parathas n more) | 11 | 5 | 1 | 1 | 4 |
| Snacks ( Fries ,Nachos & Maggi) | 11 | 5 | 1 | 1 | 4 |
| COMBOS | 8 | 1 | 3 | 3 | 1 |
| Cold Coffee | 6 | 1 | 2 | 2 | 1 |
| MEALS | 6 | 2 | 1 | 1 | 2 |
| Hot Coffee | 4 | 1 | 1 | 1 | 1 |
| JAIN SPECIAL | 4 | 1 | 1 | 1 | 1 |
| OTHERS | 4 | 0 | 2 | 2 | 0 |
| Biryani & Pulao | 3 | 1 | 1 | 1 | 0 |
| COMBO MAINS / 1 PERSON MEAL / MINI MEALS | 3 | 1 | 1 | 1 | 0 |
| COMBOS CHINESE / NORTH INDIAN / STARTERS | 3 | 2 | 1 | 0 | 0 |
| Soup | 3 | 2 | 0 | 0 | 1 |
| Dessert | 2 | 0 | 1 | 1 | 0 |
| JAIN STARTER | 2 | 0 | 1 | 1 | 0 |
| 1 PERSON MEAL  /  THALI | 1 | 1 | 0 | 0 | 0 |

---

## Noodles & Fried Rice

*Benchmarks in this category: median qty = **6**, median contribution margin = **₹175.93** per unit*

**Classifications in this category:** Star: 3, Plowhorse: 16, Puzzle: 15, Dog: 2

### Star (3)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Cocktaill Rice | D032 | 12 | 216.69 | 39.19 | 177.49 |
| Chilly Garlic Noodles  (full) | D025-F | 8 | 242.78 | 30.40 | 212.38 |
| MANCHURIAN FRIED RICE (full) | D037-F | 6 | 236.55 | 56.07 | 180.48 |

### Plowhorse (16)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Veg Fried Rice. | D034 | 307 | 144.01 | 37.45 | 106.56 |
| Paneer Fried Rice | D036 | 296 | 171.56 | 39.20 | 132.36 |
| Hakka Noodles | D027 | 251 | 165.19 | 34.90 | 130.29 |
| Manchurian Noodles | D031 | 161 | 176.54 | 40.87 | 135.67 |
| Veg Fried Rice | D034 | 74 | 175.24 | 37.45 | 137.79 |
| Schezwan Noodles | D029 | 73 | 170.97 | 41.40 | 129.57 |
| Chili Garlic Noodles | D025 | 65 | 179.86 | 30.40 | 149.46 |
| Manchurian Fried Rice | D037 | 41 | 183.46 | 56.07 | 127.39 |
| Chili Garlic Noodlesula | D025 | 27 | 175.84 | 30.40 | 145.45 |
| Paneer Noodles | D028 | 26 | 193.63 | 36.50 | 157.14 |
| Veg Noodls | D026 | 22 | 165.37 | 30.40 | 134.97 |
| Schezwan Fried Rice | D035 | 21 | 181.41 | 34.20 | 147.21 |
| Veg Noodles | D026 | 17 | 172.55 | 30.40 | 142.16 |
| Manchurian Fried Rice (full) | D037-F | 13 | 168.34 | 56.07 | 112.27 |
| Cocktaill Rice (650ml) | D032 | 6 | 182.28 | 39.19 | 143.09 |
| Paneer Schezwan Fried Rice | D185 | 6 | 190.85 | 50.20 | 140.65 |

### Puzzle (15)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| COCKTAIL RICE | D032 | 5 | 253.82 | 39.19 | 214.63 |
| Chilly Garlic Noodles (full) | D025-F | 4 | 222.94 | 30.40 | 192.55 |
| Chinese Manchurian Bowl ( Noodles/rice ) (Fried Rice) | — | 3 | 232.40 | 0.00 | 232.40 |
| Hakka Noodles (full) | D027-F | 3 | 232.40 | 34.90 | 197.50 |
| Manchurian Bowl ( Noodles/rice ) (Fried Rice) | D037 | 3 | 269.07 | 56.07 | 213.00 |
| Manchurian Bowl ( Noodles/rice ) (Noodles) | D031 | 2 | 249.00 | 40.87 | 208.13 |
| SCHEZWAN FRIED RICE (full) | D035-F | 2 | 239.00 | 34.20 | 204.80 |
| CHINSE MANCHURIAN BOWL | — | 1 | 249.00 | 0.00 | 249.00 |
| Chinese Manchurian Bowl ( Noodles/rice ) (Noodles) | — | 1 | 249.00 | 0.00 | 249.00 |
| Chinese Manchurian Bowl (Fried Rice) | — | 1 | 179.00 | 0.00 | 179.00 |
| MANCHURIAN NOODLES (full) | D031-F | 1 | 233.10 | 40.87 | 192.23 |
| PANEER FRIED RICE (full) | D036-F | 1 | 259.00 | 45.00 | 214.00 |
| PANEER SCHEZWAN NOODLES (full) | — | 1 | 239.00 | 0.00 | 239.00 |
| Schezwan Fried Rice (full) | D035-F | 1 | 239.00 | 34.20 | 204.80 |
| VEG FRIED RICE (full) | D034-F | 1 | 239.00 | 37.45 | 201.55 |

### Dog (2)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Manchurian Noodles (full) | D031-F | 3 | 215.24 | 40.87 | 174.37 |
| Paneer Fried Rice (full) | D036-F | 1 | 144.06 | 45.00 | 99.06 |

---

## Breads / Dal / Rice

*Benchmarks in this category: median qty = **69**, median contribution margin = **₹112.09** per unit*

**Classifications in this category:** Star: 6, Plowhorse: 7, Puzzle: 7, Dog: 5

### Star (6)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Dal Tadka | D063 | 470 | 167.25 | 30.11 | 137.13 |
| Jeera Rice | D092 | 405 | 151.76 | 18.72 | 133.04 |
| Masala Dal Khichdi | D096 | 380 | 159.85 | 21.23 | 138.62 |
| Veg Biryani | D097 | 335 | 178.73 | 31.39 | 147.35 |
| Steam Rice | D091 | 97 | 127.69 | 15.60 | 112.09 |
| Dal Fry | D062 | 88 | 163.62 | 27.45 | 136.16 |

### Plowhorse (7)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Tandoori Roti | D073 | 2099 | 24.10 | 1.01 | 23.09 |
| Butter Naan | D076 | 1803 | 37.59 | 5.92 | 31.67 |
| Butter Tandoori Roti | D074 | 1215 | 29.47 | 3.76 | 25.71 |
| Garlic Butter Naan | D078 | 729 | 60.03 | 6.81 | 53.23 |
| Laccha Paratha | D079 | 139 | 58.18 | 2.91 | 55.27 |
| Jeera Rice Half | D9016 | 110 | 93.14 | 9.36 | 83.78 |
| Pyaz Kulcha (roti) | D075 | 69 | 41.65 | 6.14 | 35.51 |

### Puzzle (7)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Punjabi Dal Tadka | D064 | 56 | 170.54 | 24.06 | 146.48 |
| Dal Makhani Special | D061 | 53 | 195.60 | 28.62 | 166.98 |
| Garlic Jeera Rice | D093 | 18 | 164.47 | 40.07 | 124.40 |
| Jeera Garlic Rice | D093 | 5 | 158.02 | 40.07 | 117.95 |
| DAL KOLHAPURI | D060 | 2 | 229.00 | 47.89 | 181.11 |
| Dal Kolhapuri | D060 | 2 | 191.28 | 47.89 | 143.39 |
| Dal Dhabha | — | 1 | 145.42 | 0.00 | 145.42 |

### Dog (5)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Garlic Naan | D077 | 31 | 55.65 | 7.12 | 48.52 |
| Steam Rice Half | D9029 | 30 | 93.54 | 7.80 | 85.74 |
| Pyaz Kulcha (Roti) | D075 | 26 | 43.27 | 6.14 | 37.13 |
| Plain Naan | D1023 | 18 | 34.02 | 3.80 | 30.22 |
| Half Dal Fry | DD4 | 8 | 111.15 | 20.59 | 90.56 |

---

## Pasta & Pizzas

*Benchmarks in this category: median qty = **26**, median contribution margin = **₹99.83500000000001** per unit*

**Classifications in this category:** Star: 6, Plowhorse: 5, Puzzle: 5, Dog: 6

### Star (6)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Alfredo Pasta (white Sause) | D159 | 225 | 217.07 | 97.78 | 119.29 |
| Paneer Makhani Pizza (Regular) | D140 | 44 | 290.40 | 143.43 | 146.97 |
| Pink Sause Pasta | D161 | 42 | 232.26 | 105.73 | 126.53 |
| Peri Peri Pizza | D143 | 36 | 175.98 | 53.28 | 122.70 |
| Veg Pizza (Regular) | D139 | 35 | 206.64 | 106.02 | 100.62 |
| Loaded Pizza | D144 | 30 | 221.62 | 117.40 | 104.22 |

### Plowhorse (5)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Paneer Makhani Pizza [Regular] | D140 | 66 | 161.01 | 143.43 | 17.57 |
| Cheese Corn Pizza | D141 | 56 | 178.78 | 110.72 | 68.06 |
| Paneer Makhani Pizza | D140 | 44 | 215.80 | 143.43 | 72.37 |
| Arrabiata Pasta (red Sause) | D160 | 43 | 207.02 | 107.97 | 99.05 |
| Veg Pizza | D139 | 30 | 193.49 | 106.02 | 87.48 |

### Puzzle (5)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Paneer Schezwan Pizza | D145 | 22 | 208.69 | 84.30 | 124.39 |
| Cheese Corn Pizza (Regular) | D141 | 19 | 219.08 | 110.72 | 108.36 |
| Margherita Pizza (Regular) | D142 | 12 | 265.95 | 105.41 | 160.54 |
| Peri Peri Pizza (Regular) | D143 | 12 | 224.58 | 53.28 | 171.30 |
| Loaded Pizza (Regular) | D144 | 2 | 232.40 | 117.40 | 115.00 |

### Dog (6)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Margherita Pizza | D142 | 18 | 176.94 | 105.41 | 71.53 |
| Loaded Pizza [Regular] | D144 | 14 | 205.67 | 117.40 | 88.27 |
| Cheese Corn Pizza [Regular] | D141 | 9 | 172.52 | 110.72 | 61.80 |
| Margherita Pizza [Regular] | D142 | 4 | 162.00 | 105.41 | 56.59 |
| Peri Peri Pizza [Regular] | D143 | 2 | 150.90 | 53.28 | 97.62 |
| Veg Pizza [Regular] | D139 | 1 | 139.00 | 106.02 | 32.98 |

---

## Paneer Main course

*Benchmarks in this category: median qty = **27**, median contribution margin = **₹204.305** per unit*

**Classifications in this category:** Star: 5, Plowhorse: 6, Puzzle: 5, Dog: 4

### Star (5)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Paneer Angara | D051 | 201 | 269.90 | 46.91 | 222.99 |
| Palak Paneer | D9019 | 57 | 265.97 | 32.47 | 233.50 |
| Paneer Kofta | D9023 | 29 | 272.30 | 51.15 | 221.15 |
| Lahsuni Paneer | D046 | 27 | 257.02 | 32.47 | 224.56 |
| Shahi Paneer | D048 | 27 | 270.94 | 64.46 | 206.48 |

### Plowhorse (6)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Paneer Butter Masala | D039 | 443 | 239.99 | 71.55 | 168.44 |
| Kadhhai Paneer | D040 | 301 | 254.13 | 57.53 | 196.59 |
| Paneer Kolhapuri | D047 | 172 | 241.95 | 75.51 | 166.44 |
| Paneer Tikka Masala | D042 | 153 | 277.80 | 74.86 | 202.93 |
| Paneer Lababdar | D041 | 122 | 256.51 | 101.74 | 154.76 |
| Paneer Punjabi | D045 | 67 | 255.24 | 75.29 | 179.95 |

### Puzzle (5)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Paneer Tawa Masala | D050 | 22 | 285.59 | 74.52 | 211.07 |
| Lahsuni Paner | D046 | 17 | 241.94 | 32.47 | 209.47 |
| Paneer Takatak | D9024 | 13 | 263.22 | 57.53 | 205.68 |
| Paneer Bhurji | D039 | 4 | 312.55 | 71.55 | 241.00 |
| Paneer Khurchan | D042 | 1 | 296.10 | 74.86 | 221.24 |

### Dog (4)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Paneer Cheese Masala | D9021 | 22 | 251.98 | 57.53 | 194.45 |
| Mutter Paneer | D049 | 17 | 267.54 | 70.09 | 197.45 |
| Paneer Do Pyaza | D9022 | 9 | 253.93 | 57.53 | 196.40 |
| Lehsuni Palak Corn | D9017 | 2 | 229.00 | 32.47 | 196.53 |

---

## Veg Main Course

*Benchmarks in this category: median qty = **20**, median contribution margin = **₹142.74** per unit*

**Classifications in this category:** Star: 4, Plowhorse: 5, Puzzle: 5, Dog: 3

### Star (4)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Mushroom Masala | D055 | 78 | 245.08 | 57.53 | 187.55 |
| Veg Keema Kasturi | D056 | 53 | 207.20 | 64.46 | 142.74 |
| Veg Angara | D053 | 24 | 212.69 | 46.91 | 165.78 |
| MUSHROOM DO PYAZA | D055 | 20 | 263.62 | 57.53 | 206.09 |

### Plowhorse (5)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Mix Veg | D059 | 191 | 158.01 | 64.44 | 93.58 |
| Veg Kolhapuri | D060 | 166 | 169.15 | 47.89 | 121.26 |
| Veg Kofta | D054 | 101 | 180.08 | 51.15 | 128.93 |
| Sev Tamatar | D058 | 93 | 155.47 | 52.73 | 102.74 |
| Veg Kadhai | D052 | 30 | 197.66 | 72.02 | 125.64 |

### Puzzle (5)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Malai Kofta | D071 | 19 | 303.82 | 81.68 | 222.14 |
| Kaju Curry | D072 | 11 | 331.90 | 177.31 | 154.59 |
| Aloo Gobi LEHSUNI | D057 | 7 | 186.30 | 30.33 | 155.97 |
| KUMBH KADHAI | D052 | 4 | 350.55 | 72.02 | 278.53 |
| Methi Aloo | — | 2 | 154.99 | 0.00 | 154.99 |

### Dog (3)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Aloo Gobi Mutter | D057 | 18 | 136.71 | 30.33 | 106.37 |
| Corn Palak | D9007 | 16 | 155.91 | 32.47 | 123.44 |
| Half Dal Tadka | D9013 | 12 | 125.24 | 15.06 | 110.18 |

---

## Salad - Papad - Raita

*Benchmarks in this category: median qty = **23.5**, median contribution margin = **₹35.31** per unit*

**Classifications in this category:** Star: 3, Plowhorse: 5, Puzzle: 5, Dog: 3

### Star (3)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Butter Milk | D087 | 80 | 60.33 | 13.00 | 47.33 |
| Boondi Raita | D086 | 55 | 60.82 | 23.70 | 37.12 |
| Fried Masala Papad ( Masala Alg Se) | D067 | 42 | 53.95 | 16.49 | 37.46 |

### Plowhorse (5)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Fried Masala Papad | D067 | 424 | 50.31 | 16.49 | 33.82 |
| Roasted Papad | D065 | 117 | 29.89 | 8.00 | 21.89 |
| Mix Raita | D085 | 64 | 60.42 | 35.85 | 24.57 |
| Fried Papad | D066 | 52 | 34.23 | 8.00 | 26.23 |
| Green Salad | D081 | 24 | 65.40 | 45.00 | 20.40 |

### Puzzle (5)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Roasted Masala Papad | D067 | 23 | 53.33 | 16.49 | 36.84 |
| Dahi Kachumber | D083 | 11 | 85.47 | 30.70 | 54.77 |
| Curd | D084 | 5 | 58.40 | 21.60 | 36.80 |
| Roasted Masala Papad(masala Alg Se) | D065 | 2 | 55.00 | 8.00 | 47.00 |
| Chola Mashal Salad | D9001 | 1 | 99.00 | 45.00 | 54.00 |

### Dog (3)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Masala Papad | D067 | 7 | 43.88 | 16.49 | 27.39 |
| Kachumbar Salad | D082 | 2 | 69.00 | 40.85 | 28.15 |
| Kachumber Salad | D082 | 2 | 57.85 | 40.85 | 17.00 |

---

## Starters

*Benchmarks in this category: median qty = **84**, median contribution margin = **₹109.875** per unit*

**Classifications in this category:** Star: 4, Plowhorse: 4, Puzzle: 4, Dog: 4

### Star (4)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Chilly Paneer (Semi Gravy) | D013 | 218 | 188.36 | 42.70 | 145.66 |
| Paneer Tikka | D018 | 146 | 199.73 | 80.80 | 118.93 |
| Chilly Mushroom | D182 | 100 | 203.89 | 40.10 | 163.79 |
| Crispy Corn | D015 | 94 | 191.59 | 19.92 | 171.67 |

### Plowhorse (4)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Crispy Veg | D010 | 1033 | 164.66 | 76.38 | 88.28 |
| Manchurian (Semi Gravy) | D011 | 226 | 172.23 | 71.38 | 100.85 |
| Hara Bhara Kebab | D017 | 144 | 178.13 | 184.78 | -6.66 |
| Honey Chilli Potato | D012 | 135 | 167.06 | 69.70 | 97.36 |

### Puzzle (4)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Honey Chilly Potato | D012 | 71 | 187.77 | 69.70 | 118.07 |
| Paneer 65 | D014 | 50 | 204.89 | 40.68 | 164.21 |
| Chilly Paneer (Dry) | D013 | 48 | 187.58 | 42.70 | 144.88 |
| Chilly Paneer (Gravy) | D013 | 40 | 193.55 | 42.70 | 150.85 |

### Dog (4)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Manchurian (Dry) | D011 | 74 | 165.16 | 71.38 | 93.78 |
| Manchurian (Gravy) | D011 | 62 | 173.06 | 71.38 | 101.68 |
| Paneer Crispy | D9035 | 32 | 141.80 | 140.38 | 1.42 |
| Gobi Manchurian | D016 | 12 | 107.40 | 71.38 | 36.02 |

---

## Drinks ( Beverages )

*Benchmarks in this category: median qty = **29**, median contribution margin = **₹23.99** per unit*

**Classifications in this category:** Star: 3, Plowhorse: 5, Puzzle: 5, Dog: 2

### Star (3)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Virgin Mojito | D123 | 46 | 111.22 | 36.21 | 75.01 |
| Lemon Soda | D088 | 41 | 58.37 | 13.00 | 45.37 |
| Blue Ocean Mojito | D124 | 29 | 112.87 | 31.13 | 81.74 |

### Plowhorse (5)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Water Bottle | D9033 | 1470 | 19.34 | 8.00 | 11.34 |
| Coke | D089 | 166 | 27.90 | 17.50 | 10.40 |
| Thumbsup | D125 | 96 | 28.03 | 17.50 | 10.53 |
| Sprite | D089 | 61 | 28.55 | 17.50 | 11.05 |
| Small Water | D9027 | 51 | 11.81 | 5.00 | 6.81 |

### Puzzle (5)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Diet Coke 300 Ml | D9009 | 18 | 65.95 | 17.50 | 48.45 |
| Coke Float | D122 | 13 | 89.28 | 25.25 | 64.03 |
| Peach Iced Tea | D121 | 12 | 79.28 | 13.00 | 66.28 |
| Classic Lassi | D9003 | 6 | 66.85 | 15.00 | 51.85 |
| Red Bull | D9025 | 3 | 143.99 | 120.00 | 23.99 |

### Dog (2)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Fanta | D089 | 21 | 29.43 | 17.50 | 11.93 |
| Diet Coke | D9008 | 2 | 40.50 | 17.50 | 23.00 |

---

## Burgers & Sandwiches

*Benchmarks in this category: median qty = **39**, median contribution margin = **₹92.15** per unit*

**Classifications in this category:** Star: 2, Plowhorse: 5, Puzzle: 5, Dog: 1

### Star (2)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Aloo Tikki Burger | D146 | 51 | 136.42 | 26.92 | 109.50 |
| Cheese Burger | D147 | 40 | 129.45 | 26.60 | 102.85 |

### Plowhorse (5)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Cheese Corn Sandwich | D153 | 202 | 131.40 | 43.14 | 88.26 |
| Paneer Tikka Sandwich | D155 | 188 | 144.98 | 57.13 | 87.85 |
| Maharaja Burger | D150 | 59 | 134.27 | 75.64 | 58.63 |
| Peri Peri Burger | D148 | 58 | 110.94 | 29.46 | 81.48 |
| Makhani Sandwich | D151 | 39 | 119.06 | 38.54 | 80.52 |

### Puzzle (5)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Vegetable Sandwich | D152 | 35 | 127.55 | 31.72 | 95.83 |
| Bombay Sandwich | D157 | 26 | 139.92 | 45.82 | 94.10 |
| Paneer Schezwan Sandwich | D156 | 23 | 152.81 | 39.99 | 112.81 |
| Mexican Sandwich | D154 | 15 | 129.30 | 37.15 | 92.15 |
| Veggie Burger | D149 | 7 | 134.53 | 27.97 | 106.56 |

### Dog (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Pizza Sandwich | D158 | 19 | 152.76 | 75.46 | 77.29 |

---

## Shakes & Desserts

*Benchmarks in this category: median qty = **31**, median contribution margin = **₹73.53** per unit*

**Classifications in this category:** Star: 3, Plowhorse: 4, Puzzle: 4, Dog: 2

### Star (3)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Classic Chocolate Shake | D131 | 75 | 141.83 | 68.30 | 73.53 |
| Hot Brownie With Ice Cream | D102 | 40 | 155.71 | 79.40 | 76.31 |
| Blueberry Shake | D137 | 34 | 142.47 | 44.38 | 98.09 |

### Plowhorse (4)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Chocolate Brownie Shake | D134 | 75 | 153.51 | 99.80 | 53.71 |
| Ice Cream Chocolate | D104 | 64 | 37.23 | 33.85 | 3.38 |
| Ice Cream Vanilla | D104 | 33 | 38.30 | 33.85 | 4.45 |
| Kit Kat Shake | D133 | 31 | 142.53 | 87.11 | 55.42 |

### Puzzle (4)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Mango Shake | D138 | 20 | 155.55 | 65.88 | 89.67 |
| Sizzling Brownie | D106 | 13 | 211.42 | 78.03 | 133.40 |
| Hazelnut Cold Coffee | D130 | 11 | 159.57 | 45.30 | 114.27 |
| Brownie With Chocolate Sauce | D101 | 10 | 125.14 | 4.53 | 120.61 |

### Dog (2)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Ice Cream Mango | D104 | 28 | 37.30 | 33.85 | 3.45 |
| Gulab Jamun With Ice Cream | D105 | 17 | 76.59 | 47.50 | 29.09 |

---

## North Indian (Chole Bhature & Parathas n more)

*Benchmarks in this category: median qty = **44**, median contribution margin = **₹82.63** per unit*

**Classifications in this category:** Star: 5, Plowhorse: 1, Puzzle: 1, Dog: 4

### Star (5)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Chole Kulche | D001 | 519 | 143.52 | 7.77 | 135.75 |
| Chole Bhature | D002 | 373 | 145.96 | 25.20 | 120.75 |
| Aloo Paratha | D006 | 225 | 94.36 | 3.06 | 91.30 |
| Paneer Paratha | D009 | 202 | 109.24 | 26.61 | 82.63 |
| Aloo Lehsuni Paratha | D008 | 163 | 104.37 | 10.01 | 94.36 |

### Plowhorse (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Mix Veg Paratha | D007 | 44 | 90.07 | 29.78 | 60.29 |

### Puzzle (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Onion Paratha | D005 | 9 | 97.83 | 12.40 | 85.44 |

### Dog (4)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| ADDON KULCHA / BHATURA (BHATURA) | — | 3 | 37.33 | 0.00 | 37.33 |
| Addon Bhatura (BHATURA) | — | 2 | 19.94 | 0.00 | 19.94 |
| Addon Bhatura (Bhatura) | — | 2 | 32.53 | 0.00 | 32.53 |
| Addon Bhatura (KULCHA) | — | 2 | 30.64 | 0.00 | 30.64 |

---

## Snacks ( Fries ,Nachos & Maggi)

*Benchmarks in this category: median qty = **21**, median contribution margin = **₹74.88** per unit*

**Classifications in this category:** Star: 5, Plowhorse: 1, Puzzle: 1, Dog: 4

### Star (5)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Peri Peri Fries | D112 | 282 | 125.48 | 50.60 | 74.88 |
| Mexican Loaded Cheese Nachos | D116 | 55 | 161.19 | 47.70 | 113.49 |
| Cheese Fries | D113 | 49 | 137.78 | 47.70 | 90.08 |
| Classic French Fries | D114 | 37 | 119.42 | 43.80 | 75.62 |
| Vegetable Maggi | D165 | 21 | 125.03 | 41.46 | 83.57 |

### Plowhorse (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Salted Fries | D114 | 73 | 115.62 | 43.80 | 71.82 |

### Puzzle (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Punjabi Maggi | D166 | 16 | 135.61 | 59.84 | 75.77 |

### Dog (4)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Plain Maggi | D162 | 13 | 84.14 | 31.00 | 53.14 |
| Peri Peri Maggi | D163 | 10 | 115.27 | 49.20 | 66.07 |
| Cheese Corn Maggi | D164 | 7 | 119.34 | 44.92 | 74.42 |
| Classic Nachos | D115 | 2 | 90.40 | 47.70 | 42.70 |

---

## COMBOS

*Benchmarks in this category: median qty = **1.5**, median contribution margin = **₹324.105** per unit*

**Classifications in this category:** Star: 1, Plowhorse: 3, Puzzle: 3, Dog: 1

### Star (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Starter Box ( For 3 ) | D9028 | 2 | 599.00 | 0.00 | 599.00 |

### Plowhorse (3)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Chole Kulche + Tawa Pulao + Raita | D9002 | 73 | 226.98 | 73.68 | 153.30 |
| Veg Dum Biryani + Raita + Gulab Jamun | D9031 | 69 | 213.27 | 101.09 | 112.18 |
| Friends Starter Box ( For 2 ) | DD48 | 6 | 312.96 | 108.83 | 204.13 |

### Puzzle (3)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Family Veg Feast | DD21 | 1 | 999.00 | 149.08 | 849.92 |
| Friends Starter Box ( For 3 ) | D9028 | 1 | 599.00 | 0.00 | 599.00 |
| North Indian Craving Combo | DD45 | 1 | 541.41 | 97.33 | 444.08 |

### Dog (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| CHINESE COMBO ( For 2 ) (Fried Rice) | — | 1 | 1.00 | 0.00 | 1.00 |

---

## Cold Coffee

*Benchmarks in this category: median qty = **37**, median contribution margin = **₹79.96000000000001** per unit*

**Classifications in this category:** Star: 1, Plowhorse: 2, Puzzle: 2, Dog: 1

### Star (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Cold Coffee | D127 | 205 | 120.07 | 39.30 | 80.77 |

### Plowhorse (2)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Brownie Cold Coffee | D129 | 51 | 153.85 | 74.70 | 79.15 |
| Chocolate Oreo Shake | D132 | 40 | 138.66 | 68.30 | 70.36 |

### Puzzle (2)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Strawberry Shake | D136 | 14 | 133.60 | 35.38 | 98.22 |
| Thick Cold Coffee | DD6 | 8 | 133.79 | 47.05 | 86.74 |

### Dog (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Choco Cold Coffee | D128 | 34 | 134.66 | 69.00 | 65.66 |

---

## MEALS

*Benchmarks in this category: median qty = **59**, median contribution margin = **₹141.92** per unit*

**Classifications in this category:** Star: 2, Plowhorse: 1, Puzzle: 1, Dog: 2

### Star (2)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Fast Track Delux Mini Meal | D107 | 108 | 213.49 | 69.79 | 143.70 |
| Skywalk Special Veg Thali | DD47 | 61 | 331.72 | 69.79 | 261.93 |

### Plowhorse (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Paneer Punjabi Rice Bowl | D168 | 78 | 166.23 | 48.99 | 117.23 |

### Puzzle (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Paneer Butter Masala Rice | D167 | 12 | 184.08 | 28.68 | 155.39 |

### Dog (2)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Fast Track Mini Meal | D108 | 57 | 165.75 | 46.92 | 118.83 |
| Paneer Butter Masala Bowl | D167 | 54 | 168.82 | 28.68 | 140.14 |

---

## Hot Coffee

*Benchmarks in this category: median qty = **30**, median contribution margin = **₹11.005** per unit*

**Classifications in this category:** Star: 1, Plowhorse: 1, Puzzle: 1, Dog: 1

### Star (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Cappuccino | D119 | 49 | 67.45 | 39.30 | 28.15 |

### Plowhorse (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Classic Hot Coffee | D118 | 133 | 47.16 | 39.30 | 7.86 |

### Puzzle (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Tea | D120 | 11 | 27.15 | 13.00 | 14.15 |

### Dog (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Black Coffee | D117 | 11 | 45.27 | 39.30 | 5.97 |

---

## JAIN SPECIAL

*Benchmarks in this category: median qty = **8.5**, median contribution margin = **₹185.23000000000002** per unit*

**Classifications in this category:** Star: 1, Plowhorse: 1, Puzzle: 1, Dog: 1

### Star (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Jain Kadhai Paneer | D040 | 9 | 276.45 | 57.53 | 218.91 |

### Plowhorse (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Jain Mix Veg | D059 | 13 | 194.02 | 64.44 | 129.58 |

### Puzzle (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Jain Paneer Butter Masala | D039 | 8 | 298.04 | 71.55 | 226.49 |

### Dog (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Jain Dal Fry | D062 | 1 | 179.00 | 27.45 | 151.55 |

---

## OTHERS

*Benchmarks in this category: median qty = **59**, median contribution margin = **₹6.865** per unit*

**Classifications in this category:** Star: 0, Plowhorse: 2, Puzzle: 2, Dog: 0

### Star (0)

_None in this period._

### Plowhorse (2)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Container 1 | D9005 | 93 | 9.73 | 5.00 | 4.73 |
| Add On 3 | D10201 | 74 | 27.73 | 24.50 | 3.23 |

### Puzzle (2)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Container 2 | D9006 | 44 | 19.39 | 10.00 | 9.39 |
| Paneer | D9020 | 1 | 29.00 | 20.00 | 9.00 |

### Dog (0)

_None in this period._

---

## Biryani & Pulao

*Benchmarks in this category: median qty = **67**, median contribution margin = **₹167.37** per unit*

**Classifications in this category:** Star: 1, Plowhorse: 1, Puzzle: 1, Dog: 0

### Star (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Veg Dum Biryani | D098 | 352 | 198.76 | 31.39 | 167.37 |

### Plowhorse (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Veg Tawa Pulao | D095 | 67 | 168.85 | 30.05 | 138.79 |

### Puzzle (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Veg Pulao | D094 | 24 | 196.42 | 28.19 | 168.23 |

### Dog (0)

_None in this period._

---

## COMBO MAINS / 1 PERSON MEAL / MINI MEALS

*Benchmarks in this category: median qty = **7**, median contribution margin = **₹168.42** per unit*

**Classifications in this category:** Star: 1, Plowhorse: 1, Puzzle: 1, Dog: 0

### Star (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Fast Track Delux Mini Meal / Special Thali | D107 | 38 | 268.98 | 69.79 | 199.19 |

### Plowhorse (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Dal Makhani Ricebowl | D061 | 7 | 181.86 | 28.62 | 153.24 |

### Puzzle (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Paneer Butter Masala Rice Bowl | D167 | 2 | 197.10 | 28.68 | 168.42 |

### Dog (0)

_None in this period._

---

## COMBOS CHINESE / NORTH INDIAN / STARTERS

*Benchmarks in this category: median qty = **1**, median contribution margin = **₹219** per unit*

**Classifications in this category:** Star: 2, Plowhorse: 1, Puzzle: 0, Dog: 0

### Star (2)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Noodles / Fried Rice With Manchurian Greavy (Noodles) | — | 1 | 339.00 | 0.00 | 339.00 |
| Paneer Starter Craving | — | 1 | 219.00 | 0.00 | 219.00 |

### Plowhorse (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Chilly Paneer + Veg Fried Rice | D9034 | 3 | 296.85 | 80.15 | 216.70 |

### Puzzle (0)

_None in this period._

### Dog (0)

_None in this period._

---

## Soup

*Benchmarks in this category: median qty = **53**, median contribution margin = **₹137.33** per unit*

**Classifications in this category:** Star: 2, Plowhorse: 0, Puzzle: 0, Dog: 1

### Star (2)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Manchow Soup | D023 | 162 | 154.39 | 17.06 | 137.33 |
| Hot And Sour Soup | D022 | 53 | 156.00 | 16.22 | 139.78 |

### Plowhorse (0)

_None in this period._

### Puzzle (0)

_None in this period._

### Dog (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Tomato Soup | D021 | 38 | 147.04 | 26.29 | 120.75 |

---

## Dessert

*Benchmarks in this category: median qty = **71**, median contribution margin = **₹46.175000000000004** per unit*

**Classifications in this category:** Star: 0, Plowhorse: 1, Puzzle: 1, Dog: 0

### Star (0)

_None in this period._

### Plowhorse (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Gulab Jamun | D103 | 138 | 22.79 | 35.00 | -12.21 |

### Puzzle (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Classic Choco Brownie | D101 | 4 | 109.09 | 4.53 | 104.56 |

### Dog (0)

_None in this period._

---

## JAIN STARTER

*Benchmarks in this category: median qty = **1.5**, median contribution margin = **₹126.42500000000001** per unit*

**Classifications in this category:** Star: 0, Plowhorse: 1, Puzzle: 1, Dog: 0

### Star (0)

_None in this period._

### Plowhorse (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Jain Paneer Tikka | D018 | 2 | 201.00 | 80.80 | 120.20 |

### Puzzle (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Jain Fried Rice | D034 | 1 | 170.10 | 37.45 | 132.65 |

### Dog (0)

_None in this period._

---

## 1 PERSON MEAL  /  THALI

*Benchmarks in this category: median qty = **4**, median contribution margin = **₹131.88** per unit*

**Classifications in this category:** Star: 1, Plowhorse: 0, Puzzle: 0, Dog: 0

### Star (1)

| Dish (POS name) | Dish code | Qty sold | Avg sell/unit | Dish cost | Contribution margin |
|---|---|---:|---:|---:|---:|
| Chola Mashala Rice Bowl | D170 | 4 | 177.03 | 45.14 | 131.88 |

### Plowhorse (0)

_None in this period._

### Puzzle (0)

_None in this period._

### Dog (0)

_None in this period._

---
