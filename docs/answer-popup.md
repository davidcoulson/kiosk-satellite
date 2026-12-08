# Answer popup

A small card dashboard shown over whatever is on the screen, without replacing it. It is meant for a voice answer: a movie, a recipe, or where the cat is. It wears the dashboard's skin like the more info dialog does. By default it stands in the top right corner, 30 to 35% of the screen's width and as tall as its cards, and leaves the dashboard beside it undimmed; `bottom_right` grows it up from the bottom right corner instead, and `center` puts it in the middle over a dimmed screen, a third to half of the width (a phone always gets a sheet from the bottom).

It closes when someone taps outside it or taps the **X**, when its `timeout` runs out, with Back, and (if you ask) when the voice session that opened it ends. A new popup replaces the one on screen. Its cards can be anything a [native dashboard](native-dashboards.md) draws, including the [Floor plan](#floor-plan-card) card.

While the screensaver dims the panel, a popup lifts the dimming as a [notification](esphome.md#notifications) does. The popup refuses to open while a dashboard is in edit mode. It is passive, like a notification, so Lockdown Mode does not stop it. In lockdown nothing answers a touch, so give it a `timeout`.

## Ways to open it

**A stored dashboard.** `ks://popup/<dashboard>` shows the cards of that [native dashboard's](native-dashboards.md) first view in a popup, and `ks://popup/<dashboard>/<view>` the cards of that view, in the same places a [dashboard link](dashboard-links.md) works.

**Cards you send.** The cards are the same JSON as a section's `cards` in a native dashboard, as JSON or YAML text. A list, `{cards: [...]}` or a single card all work, up to 12 cards and 64 KB.

**The `popup` action.** `esphome.<node name>_popup` (see [ESPHome](esphome.md)). Every argument is required by Home Assistant, so empty means "not given".

| Argument | What it does |
| --- | --- |
| `cards` | The cards, as JSON or YAML text. Leave empty to use `dashboard` instead. |
| `dashboard` | A stored dashboard's path, used when `cards` is empty. |
| `view` | The view of that dashboard. Empty is its first. |
| `title` | A heading over the cards, up to 200 characters. |
| `timeout` | Seconds until it closes by itself, up to 3600. `0` stays until closed. |
| `size` | `small`, `medium` (also when empty) or `large`. In a corner, small is 30% of the screen's width and the others 35%; large may also take the full height. |
| `position` | `top_right` (also when empty), `bottom_right` or `center`. |
| `close_on_voice_end` | Closes it when the voice session ends. |

`esphome.<node name>_popup_close` closes it. Anything that is not a card, too many cards, a bad path, size or timeout is refused with an error before anything is drawn.

**The remote API.** The commands `showPopup` (`cards`, `dashboard`, `view`, `title`, `timeout`, `size`, `position`, `close_on_voice_end`) and `closePopup`, see [remote-api.md](remote-api.md).

## Let a voice assistant show things

Expose one script to your conversation agent, so it can put the answer on the screen of the kiosk that heard the question. The `satellite` field is the kiosk's ESPHome node name, which an Assist satellite automation can fill in. This script is an example to copy: it changes nothing until you add it.

```yaml
script:
  show_on_screen:
    alias: Show on screen
    description: >-
      Show an answer on the screen of the kiosk the user is talking to, as a
      card: a title, optional picture and Markdown text. Use it for movies,
      recipes and anything better read than heard.
    fields:
      kiosk:
        description: The node name of the kiosk, such as kitchen_tablet.
        example: kitchen_tablet
      title:
        description: A short heading.
      text:
        description: Markdown text to show.
      image:
        description: Optional picture URL.
    sequence:
      - action: "esphome.{{ kiosk }}_popup"
        data:
          title: "{{ title }}"
          dashboard: ""
          view: ""
          timeout: 120
          size: medium
          position: ""
          close_on_voice_end: false
          cards: >-
            {{ (([{'type': 'picture', 'image': image, 'fit_mode': 'contain',
                   'grid_options': {'columns': 12, 'rows': 4}}] if image else [])
                + [{'type': 'markdown', 'content': text}]) | tojson }}
```

Expose it in **Settings > Voice assistants > Expose**, and say in the agent's prompt which kiosk the user is on. A [Voice Satellite](voice-satellite.md) kiosk's node name is its ESPHome name.

Icons in Markdown are `<ha-icon icon="mdi:..."></ha-icon>` tags, drawn in the text color. A popup can also hold a vertical or horizontal Stack card, which is a handy way to put a picture beside its text. A horizontal stack takes each card's `grid_options.columns` as its share of the width and `gap` (pixels) as the space between its cards, and can hold one vertical stack, for a poster beside a title picture over its text. On a Picture card, `show_card: false` draws the picture with no card behind it (and nothing if it fails to load), and `alignment: left` or `right` places a `contain` picture in its box; with a Markdown card's `text_only: true` that gives a title logo over plain text.

### A movie

A Picture card with the poster, then Markdown with the facts:

```yaml
- action: esphome.kitchen_tablet_popup
  data:
    title: Dune
    dashboard: ""
    view: ""
    timeout: 120
    size: medium
    position: ""
    close_on_voice_end: false
    cards: |
      - type: picture
        image: https://image.tmdb.org/t/p/w500/d5NXSklXo0qyIYkgV94XAgMIckC.jpg
        fit_mode: contain
        grid_options: {columns: 12, rows: 5}
      - type: markdown
        content: |
          ## Dune (2021)
          <ha-icon icon="mdi:star"></ha-icon> 8.0 / 10
          &nbsp; <ha-icon icon="mdi:timer-outline"></ha-icon> 2 h 35 min

          A noble family becomes embroiled in a war for control over the galaxy's
          most valuable asset while its heir becomes troubled by visions of a
          dark future.
```

### A recipe

```yaml
- action: esphome.kitchen_tablet_popup
  data:
    title: Pancakes
    dashboard: ""
    view: ""
    timeout: 0
    size: large
    position: ""
    close_on_voice_end: false
    cards: |
      - type: picture
        image: /local/recipes/pancakes.jpg
        grid_options: {columns: 12, rows: 3}
      - type: markdown
        content: |
          <ha-icon icon="mdi:timer-outline"></ha-icon> 20 minutes
          &nbsp; <ha-icon icon="mdi:account-multiple-outline"></ha-icon> serves 4

          <ha-icon icon="mdi:cart-plus"></ha-icon> **Ingredients**
          - 1 1/2 cups flour
          - 1 cup milk
          - 1 egg
          - 2 tbsp sugar

          **Steps**
          1. Whisk everything until smooth.
          2. Rest 5 minutes.
          3. Pour 1/4 cup per pancake on a hot buttered pan.
          4. Flip when bubbles form, 2 minutes a side.
```

## Floor plan card

The `floor-plan` card draws a picture of your house with the room of each tracked entity lit up. Add it from **Add card > Information > Floor plan**.

| Setting | What it does |
| --- | --- |
| Picture | A web address, a path on Home Assistant such as `/local/floor-plan.png`, or `ks-image:<file>` for a picture uploaded to the kiosk. In the remote admin, **Upload picture** next to the field uploads one, up to 25 MB. |
| Blue picture | The same plan drawn white on blue, by the same kinds of address. |
| Look | **Follow the skin** (the default) shows the blue picture on a dark skin and the white one on a light skin, **White** and **Blue** pick one. A plan with only one picture shows it in every look. |
| Floors | Several floors: a JSON map from each floor's name to `image`, `image_blue` and `rooms`. The floor the tracked entities are on is shown, and a tap on the floor name (with the layers icon) shows the next. |
| Entities | The entities to track. Each can name its own `attribute` and `name`, and `x_attribute` and `y_attribute` (default `x` and `y`). |
| Room attribute | The attribute that holds the room, such as `area_id`. Empty reads the entity's state. |
| Rooms | A JSON map from area id or name to its corner points, `[x, y]` from 0 to 1 across the picture, `x` from the left and `y` from the top: `{"great_room": [[0.1, 0.1], [0.5, 0.1], [0.5, 0.6], [0.1, 0.6]]}`. `Great Room`, `great_room` and `great-room` are the same room. |
| Zoom | From 1 to 4. Above 1 the picture is enlarged around the marker. |
| Marker size | The marker's size in pixels, from 16 to 96 (default 28). |

Each entity can also name its own `picture`, which replaces the entity's picture in the marker.

The room whose name matches the entity's state (or the attribute) is lit, and a marker with the entity's picture, or its initial, stands in it. When the entity also reports a position, as numbers from 0 to 1 in its `x` and `y` attributes, the dot stands at that position, and the room it is in is lit even if the state does not name one. A room with fewer than three points or a point outside 0 to 1 is left out.

In the remote admin, **Draw rooms** under Rooms opens the picture: click the corners of a room, type its area id or name, and choose **Finish room**. Click a room's name to edit it, and **Save** puts the rooms in the card. For a house with several floors use **Floors**; the drawing tool works on one floor's **Rooms**.

## Map

A popup takes the dashboards' Map card (see [Native dashboards](native-dashboards.md)). For one person or phone, list it under `entities`, set `default_zoom`, and turn off `interactive` and `show_fullscreen` so a tap on the popup does not move the map:

```json
[{"type": "markdown", "text_only": true, "content": "12.3 miles from home"},
 {"type": "map", "entities": ["person.eilee"], "default_zoom": 13,
  "interactive": false, "show_fullscreen": false,
  "grid_options": {"columns": 12, "rows": 6}}]
```

### Where is Socks

Sextant gives a cat's room and spot but no coordinates, so the card lights her room. Its layout (the floor pictures and the zones, in pixels of a 2000 pixel wide picture) maps onto the card by dividing each zone corner by the picture's width and height. These are `sensor.socks_area_stable` (the stable room name) and `sensor.socks_sextant_location`, whose `area_id` attribute is the room too. This script is an example to copy; it changes nothing until you add it:

```yaml
script:
  where_is_socks:
    alias: Where is Socks
    description: Show where Socks the cat is on the screen of the kiosk that heard the question.
    fields:
      kiosk:
        description: The node name of the kiosk, such as kitchen_tablet.
    sequence:
      - action: "esphome.{{ kiosk }}_popup"
        data:
          title: Where is Socks?
          dashboard: ""
          view: ""
          timeout: 45
          size: large
          position: ""
          close_on_voice_end: false
          cards: >-
            {{ [
              {'type': 'markdown',
               'content': 'Socks is in the **' ~ states('sensor.socks_area_stable') ~ '**'
                 ~ (' on the ' ~ state_attr('sensor.socks_sextant_location', 'spot')
                    if state_attr('sensor.socks_sextant_location', 'spot') else '') ~ '.'},
              {'type': 'floor-plan',
               'image': '/local/floor-plan.png',
               'entities': [{'entity': 'sensor.socks_area_stable', 'name': 'Socks'}],
               'rooms': {
                 'great_room': [[0.05, 0.1], [0.5, 0.1], [0.5, 0.6], [0.05, 0.6]]
               },
               'grid_options': {'columns': 12, 'rows': 6}}
            ] | tojson }}
```

Fill `rooms` with your own rooms (or store the card in a [native dashboard](native-dashboards.md) and call `ks://popup/<dashboard>`, which keeps the polygons out of the script). Expose the script to your voice assistant with the description above, and say in its prompt that `kiosk` is the node name of the kiosk the user is on.
