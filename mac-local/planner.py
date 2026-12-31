"""One bounded intent per request. Never send page or file contents to this router."""
import json
import re
import assistant
import rules

INSTRUCTIONS = """Classify a user request. Respond ONLY with a single label from this list.
web: current public information, opening hours, prices, weather, local events, news, travel, shopping or places.
page: ask about the webpage being viewed.
files: search for files stored on this computer.
read: read the contents of a named file.
launch: open an installed application.
calendar: look at today's appointments.
tabs: list Safari tabs.
windows: list visible applications.
cursor: find mouse coordinates.
display: screen size or resolution.
time: local date or clock only.
note: create a note in Notes.
mail: write an email draft.
message: write a text message draft.
document: write a TextEdit document.
chat: explain, translate, write, converse, solve math or answer general knowledge.
clarify: incomplete requests, or ones that point at something not named.
unsupported: clear requests to do or control something not listed above, such as timers, reminders, device settings, calls, playing media, changing files, buying, sending or deleting.
Examples:
explain photosynthesis => chat
suggest places to stay in Nice => web
how much is 9 plus 3 => chat
move it over there => clarify
start a timer => unsupported
how do timers work => chat"""

FLOOR = 0.5  # below this confidence the app asks instead of guessing
TARGETS = {'note':'notes?', 'document':'textedit|document', 'mail':'e-?mail', 'message':'messages?', 'save':'save|export'}
DRAFT = {'note':'note', 'mail':'e-?mail', 'message':'message|text', 'document':'document'}
NO_ARG = {'beat','unsupported','chat','clarify','time','display','cursor','windows','tabs','calendar','page'}
TOOLS = NO_ARG | set(DRAFT) | {'calc','files','read','launch','web','skill','text','play','site','unsupported','beat'}
BLOCK = re.compile(r"^(?:(?:please|can you|can u|could you|would you)\s+)*(?:delete|erase|empty|wipe|purchase|buy|pay|send|submit|publish|transfer|install|uninstall|remove)\b", re.I)


def split_request(request):
    request = request.strip()[:1000]
    save = re.search(r'\s+(?:and|then)\s+(?:also\s+)?(?:save|export)\b.*$', request, re.I)
    if save:
        return request[:save.start()], 'save'
    for key, noun in TARGETS.items():
        tail = re.search(r'\s+(?:in|into|to|as)\s+(?:(?:my|a|an|the|new|a new)\s+)?(?:' + noun + r')\s*[.!]?$', request,re.I)
        if tail and re.search(r'\b(put|draft|copy|write|export|add|create|make|paste)\b',request,re.I):
            return request[:tail.start()], key
    return request, ''


FILLER = r'^(?:(?:please|pls|plz|can you|can u|could you|would you|hey|yo|bro|dude|man|ok|okay|so|just|go ahead and)[,\s]+)*'
APP = r"([\w][\w .&'+-]{0,38}?)"


def skill_arg(q):
    """Deterministic fast path: 'volume up', 'quit Safari', ... or '' when q is not a skill request."""
    q = re.sub(FILLER, '', q.strip(" .?!"), flags=re.I)
    low = q.lower()
    m = re.search(r'\bvolume\b.*?\b(?:to|at)\s+(\d{1,3})\s*(?:%|percent)?|\bvolume\s+(\d{1,3})\b|\b(\d{1,3})\s*(?:%|percent)\s+volume', low)
    if m:
        return 'volume set ' + next(g for g in m.groups() if g)
    if re.search(r'\bunmute\b', low):
        return 'volume unmute'
    if re.fullmatch(r'(?:mute|silence)(?: (?:the |my )?(?:volume|sound|audio|mac|computer|laptop|speakers?))?', low):
        return 'volume mute'
    if re.search(r'\b(?:volume|sound)\b|\blouder\b|\bquieter\b', low):
        if re.search(r'\b(?:up|raise|increase|louder|higher|crank|bump)\b', low):
            return 'volume up'
        if re.search(r'\b(?:down|lower|decrease|quieter|softer|reduce|lessen)\b', low):
            return 'volume down'
    if re.search(r'\b(?:dark|night) mode\b|\bgo dark\b|\blight mode\b', low):
        if re.search(r'\blight mode\b|\b(?:off|disable|exit|leave|stop)\b', low):
            return 'dark off'
        return 'dark toggle' if re.search(r'\b(?:toggle|switch|flip)\b', low) else 'dark on'
    if re.search(r'\b(?:screenshot|screen shot|screen capture|capture (?:my |the )?screen)\b', low) and re.match(r'(?:take|grab|capture|snap|make|screenshot|screen)', low):
        return 'screenshot'
    m = re.fullmatch(r'(?:click|press|tap|hit)(?: on)?(?: the)? (.+?)(?: button)? (?:in|on|of) (?:the )?' + APP + r'(?: app)?', q, re.I)
    if m and not re.search(r'\b(?:and|then)\b', m.group(1) + ' ' + m.group(2)):
        return 'press ' + m.group(1).strip() + ' | ' + m.group(2).strip()
    m = re.fullmatch(r'(?:type|write|enter|put)(?: out)? (.+?) (?:in|into|on) (?:the )?' + APP + r'(?: app)?', q, re.I)
    # "put it in a note" and "put Safari on the left" are not typing into an app
    if m and not re.search(r'\|', q) and not re.match(r'(?:my|a|an|your|their|there|the left|left|right|new|front|order|charge)\b', m.group(2), re.I):
        return 'type ' + m.group(1).strip(' "\'') + ' | ' + m.group(2).strip()
    m = re.fullmatch(r'(?:close|shut)(?: all| every)?(?: of)?(?: my| the)? windows(?: (?:of|in|for|from) (?:the )?' + APP + r')?(?: app)?', q, re.I)
    if m:
        return 'close windows' + (' ' + m.group(1).strip() if m.group(1) else '')
    if re.fullmatch(r'(?:minimi[sz]e|hide)(?: all| every)?(?: of)?(?: my| the)? windows', low):
        return 'minimise'
    m = re.fullmatch(r'(?:quit|exit)\s+(?:the |my )?(?!all\b|every)' + APP + r'(?: app(?:lication)?)?', q, re.I)
    if m and len(m.group(1).split()) <= 3:
        return 'quit ' + m.group(1).strip()
    m = re.fullmatch(r'hide\s+(?:the |my )?(?!all\b|every)' + APP + r'(?: app(?:lication)?)?', q, re.I)
    if m and len(m.group(1).split()) <= 3:
        return 'hide ' + m.group(1).strip()
    if re.search(r'\block (?:my |the )?(?:screen|mac|computer|laptop)\b', low):
        return 'lock'
    return ''


UNSUPPORTED = re.compile(r"\b(?:(?:set|start|make|create|add)\b.*\b(?:timers?|alarms?|stopwatch)|(?:timers?|alarms?)\b.*\b(?:for|at)\s+\d|remind(?:er)?s?\b.*\b(?:me|to)\b|remind me|do not disturb|don.t disturb|\bdnd\b|focus mode|(?:brightness|dimmer|brighter)|(?:put|send|set)\b.*\b(?:mac|computer|laptop)\b.*\bsleep|\bsleep\b.*\b(?:my|the)\s+(?:mac|computer|laptop)|(?:shut ?down|restart|reboot)\b.*\b(?:mac|computer|laptop)|(?:change|set|switch)\b.*\b(?:wallpaper|desktop background)|(?:turn|switch|toggle)\b.*\b(?:on|off)\b.*\b(?:bluetooth|wi-?fi|airdrop)|(?:connect|pair)\b.*\b(?:airpods|bluetooth|headphones|speaker))\b", re.I)
TEXT = re.compile(r"^(?:send (?:a |an )?(?:text|message|imessage) to|(?:text|message|imessage))\s+([A-Za-z][\w'-]*(?: (?-i:[A-Z][\w'-]*))?)\b[\s,:;-]*(.*)$", re.I)
ORDER = re.compile(r"^(?:(?:please|can you|can u|could you|would you|do|yo|bro)\s+)*(?:order|i want to order|i.d like to order)(?: me)?(?: a| an| some| the)?\s+(?!(?:this|that|it|these|those)\b)(.{2,80})$", re.I)
PLAY = re.compile(r"^(?:play|put on|watch|pull up)\s+(.+?)\s+(?:on|in|from|at)\s+(?:yt|youtube)\s*$|^(?:play|put on|watch)\s+(.+)$", re.I)


BEAT = re.compile(r"^(?:make|create|cook(?: me)?(?: up)?|produce|generate|build|compose)(?: me)?(?: in (?:fl studio|garageband))?(?: a| an| some| another)?(?:(?! (?:note|document|doc|e-?mail|message|folder|file|playlist)\b) [\w-]+){0,6}? (?:beat|instrumental|song|drum (?:loop|pattern|beat|track))s?\b", re.I)


def text_arg(q):
    """'Name | body' for 'text Edward saying hi' / 'bro text edward about dinner'; '' if q is not a text request."""
    m = TEXT.match(re.sub(FILLER, '', q.strip(' .?!'), flags=re.I))
    if not m:
        return ''
    name, rest = m.group(1), m.group(2).strip()
    if name.lower() in {'me', 'him', 'her', 'them', 'someone', 'somebody', 'a', 'my'}:
        return ''
    saying = re.match(r'(?:saying|that says|with the text|:)\s*(.+)$', rest, re.I)
    if saying:
        return name + ' | ' + saying.group(1)
    return name + ' | ' + (rest and assistant.generate("The user is texting " + name + ". Write ONLY the text message the user should send, casual, 1-3 sentences, no quotes, no commentary. Never claim it was sent.", "What the user wants the message to do: " + rest, 96).strip(' "\n'))


STREAM = re.compile(r"^(?:watch|open(?: up)?|pull up|put on|play|go to)\s+(?!(?:a|an|the|my|this|that|some)\b)([\w' ]{2,40}?)(?:'s)?(?:\s+(?:live ?stream|stream|live)(?:\s+on\s+(twitch|kick))?|\s+on\s+(twitch|kick))$", re.I)
NOT_MEDIA = re.compile(r"^(?:it|that|this|them|pause|next|with|along|around|chess|tetris|a game|the game|my game|games?)\b", re.I)


def stream_url(q):
    """'watch jynxzi stream' -> his channel page. Twitch unless Kick is named."""
    m = STREAM.match(re.sub(FILLER, '', q.strip(' .?!'), flags=re.I))
    if not m:
        return ''
    name = re.sub(r"[^a-z0-9_]", '', m.group(1).lower())
    return 'https://' + ('kick.com/' if (m.group(2) or m.group(3) or '').lower() == 'kick' else 'www.twitch.tv/') + name if name else ''


def play_arg(q):
    m = PLAY.match(re.sub(FILLER, '', q.strip(' .?!'), flags=re.I))
    if not m or stream_url(q) or NOT_MEDIA.match(m.group(1) or m.group(2)):
        return ''
    return re.sub(r'\s+(?:on|in|from)\s+(?:yt|youtube)$', '', m.group(1) or m.group(2), flags=re.I).strip()


SITES = {'youtube': 'https://www.youtube.com', 'google': 'https://www.google.com', 'gmail': 'https://mail.google.com',
         'github': 'https://github.com', 'reddit': 'https://www.reddit.com', 'amazon': 'https://www.amazon.com',
         'wikipedia': 'https://www.wikipedia.org', 'netflix': 'https://www.netflix.com', 'linkedin': 'https://www.linkedin.com',
         'twitter': 'https://x.com', 'apple': 'https://www.apple.com', 'google maps': 'https://www.google.com/maps'}
PANE = 'x-apple.systempreferences:com.apple.'
SETTINGS = {'wi-?fi': 'wifi-settings-extension', 'bluetooth': 'BluetoothSettings', 'battery': 'Battery-Settings.extension',
            'displays?|screen': 'Displays-Settings.extension', 'sound': 'Sound-Settings.extension',
            'notifications?': 'Notifications-Settings.extension', 'privacy|security': 'settings.PrivacySecurity.extension',
            'keyboard': 'Keyboard-Settings.extension', 'trackpad': 'Trackpad-Settings.extension',
            'network': 'Network-Settings.extension', 'wallpaper': 'Wallpaper-Settings.extension',
            'storage': 'settings.Storage', 'general': 'systempreferences.GeneralSettings'}


def site_arg(q):
    """URL for 'open youtube', 'go to apple.com', 'open wifi settings'; '' otherwise."""
    if stream_url(q):
        return stream_url(q)
    t = re.sub(FILLER, '', q.strip(' .?!'), flags=re.I)
    t = re.sub(r'\s+in (?:my |the )?(?:browser|safari)$', '', t, flags=re.I)
    m = re.fullmatch(r'(?:open(?: up)?|go to|visit|pull up|take me to|bring up|show)\s+(?:the |my )?(.+?)(?:\s+(?:website|site|page))?', t, re.I)
    if not m:
        return ''
    name = m.group(1).strip().lower()
    for pat, pane in SETTINGS.items():
        if re.fullmatch(r'(?:' + pat + r')(?: (?:settings|preferences))?', name):
            return PANE + pane
    if re.fullmatch(r'(?:' + '|'.join(map(re.escape, SITES)) + r')(?:\.com)?', name) and not re.search(r'\bapp\b', t, re.I):
        return SITES[name.removesuffix('.com')]
    if re.fullmatch(r'(?:https?://)?[a-z0-9-]+(?:\.[a-z0-9-]+)*\.(?:com|org|net|io|dev|co|app|ai|edu|gov|info)(?:/\S*)?', name):
        return name if name.startswith('http') else 'https://' + name
    return ''


QUESTION = re.compile(r"(?:.{60,}|.*\b(?:history|podcast|meaning|episodes?|article|song called)\b)|^(?:whats|what's|how|why|what|when|where|which|who|is|are|does|do|did|should|explain|tell me|find|search|look|buy|order|write|draft)\b", re.I)


def any_skill(q):
    """Whole-request instant rules first, then the older phrase rules, which a question never reaches."""
    return rules.action(q) or ('' if QUESTION.match(rules.normalize(q)) else skill_arg(q))


# Classifier labels that are a whole action by themselves, for phrasings the exact rules miss.
ACTIONS = {'volume_up': 'volume up', 'volume_down': 'volume down', 'mute': 'volume mute', 'unmute': 'volume unmute',
           'brightness_up': 'brightness up', 'brightness_down': 'brightness down', 'dark_on': 'dark on', 'dark_off': 'dark off',
           'screenshot': 'screenshot', 'screenshot_clipboard': 'screenshot clipboard', 'lock': 'lock', 'sleep': 'sleep',
           'wifi_on': 'wifi on', 'wifi_off': 'wifi off', 'battery': 'info battery', 'disk': 'info disk', 'ip': 'info ip',
           'clipboard': 'info clipboard', 'playpause': 'media playpause', 'next_track': 'media next', 'previous_track': 'media previous',
           'newtab': 'key newtab', 'closetab': 'key closetab', 'reload': 'key reload', 'undo': 'key undo', 'redo': 'key redo',
           'copy': 'key copy', 'paste': 'key paste', 'selectall': 'key selectall', 'save': 'key save', 'zoomin': 'key zoomin',
           'zoomout': 'key zoomout', 'fullscreen': 'key fullscreen', 'window_left': 'window left', 'window_right': 'window right',
           'window_max': 'window max', 'minimise': 'minimise'}
SURE = 0.7       # an action the model inferred needs more than a plain answer does
VERY_SURE = 0.9  # and one that interrupts you needs more still
INTERRUPTS = {'lock', 'sleep', 'wifi_off', 'closetab'}


def classify(q):
    """(label, probability) from the trained classifier, or None for a model without one."""
    probs = assistant.label_probs(INSTRUCTIONS, q)
    if not probs:
        return None
    label = max(probs, key=probs.get)
    return label, probs[label]


def tool_for(q):
    if any_skill(q):
        return 'skill'
    if rules.answer(q):
        return 'calc'
    if BEAT.match(re.sub(FILLER, '', q.strip(' .?!'), flags=re.I)):
        return 'beat'
    if ORDER.match(q.strip(' .?!')):
        return 'web'
    if play_arg(q):
        return 'play'
    if site_arg(q):
        return 'site'
    if TEXT.match(re.sub(FILLER, '', q.strip(' .?!'), flags=re.I)) and text_arg(q):
        return 'text'
    low = q.lower().strip(" .?!")
    guess = classify(q)
    if guess:
        label, p = guess
        if label in ACTIONS:
            return 'skill' if p >= (VERY_SURE if label in INTERRUPTS else SURE) else 'clarify'
        return label if p >= FLOOR else 'clarify'
    # A model of the user's own has no trained classifier: lean on patterns, then ask it for the label.
    if len(low.split()) < 2 and low not in {"hello", "hey", "hi", "thanks"}:
        return 'clarify'
    if UNSUPPORTED.search(q):
        return 'unsupported'
    if re.search(r'\b(?:do|move|handle|change|repeat) (?:it|that|this)\b',low):
        return 'clarify'
    if re.search(r'\b(?:draft|create|make|compose|write|prepare|start)\b',low):
        for tool, names in DRAFT.items():
            if re.search(r'\b(?:' + names + r')\b',low):
                return tool
        if 'textedit' in low:
            return 'document'
    if re.match(r'^(?:explain|translate|calculate|write|tell me a joke|make up|compose|define)\b',low) and not re.search(r'\b(?:site|page|webpage|browser|document|article|file|pdf|screen)\b',low):
        return 'chat'
    if re.fullmatch(r'(?:what (?:is|s) )?[\d\s+*/.()=-]+',low):
        return 'chat'
    if re.search(r'\b(?:find|search|locate|look for|track down|show)\b',low) and re.search(r'\b(?:files?|folders?|local|mac|computer|laptop|finder|downloads?|desktop|filenames?)\b',low):
        return 'files'
    if re.search(r'\b(?:read|preview|contents?|text inside)\b',low) and re.search(r'\w+\.\w{1,8}\b',low):
        return 'read'
    if re.search(r'\b(this (?:web)?page|current (?:web)?page|site I.m (?:viewing|on)|website I.m viewing)\b',q,re.I):
        return 'page'
    if re.match(r'^(?:open|start|launch|bring up|switch to)\s+',q,re.I) and not re.search(r'\b(?:file|tab|website|folder|page|window|link|https?)\b',q,re.I):
        return 'launch'
    if re.search(r'\b(?:today|today.s)\b',q,re.I) and re.search(r'\b(?:appointments?|meetings?|calendar|schedule|agenda)\b',q,re.I) and re.search(r'\b(?:my|our|I|today.s)\b',q,re.I):
        return 'calendar'
    if re.search(r'\b(?:open|close|opens|closes|closing|opening)\b',q,re.I) and re.search(r'\b(?:when|what time|hours)\b',q,re.I):
        return 'web'
    label = assistant.generate(INSTRUCTIONS,q,5).lower().strip(' .\n"')
    return label if label in TOOLS else 'clarify'


def argument(tool, q):
    if tool in NO_ARG:
        return ''
    if tool == 'skill':
        return any_skill(q) or ACTIONS.get((classify(q) or ('', 0))[0], '')
    if tool == 'calc':
        return rules.answer(q)
    if tool == 'text':
        return text_arg(q)
    if tool == 'play':
        return play_arg(q)
    if tool == 'site':
        return site_arg(q)
    if tool == 'web':
        if ORDER.match(q.strip(' .?!')):
            return 'order ' + ORDER.match(q.strip(' .?!')).group(1).strip() + ' online delivery'
        # search engines fix typos themselves; a model rewrite cost a whole generation and could change the meaning
        return rules.search_query(q)
    if tool == 'launch':
        name = re.sub(r'^(?:(?:plz|pls|please|can you|could you|hey)\s+)*(?:open|start|launch|bring up|switch to|go to|fire up)\s+','',q,flags=re.I)
        name = re.sub(r'\s+(?:for me|please|plz|to the front|now)$','',name,flags=re.I)
        name = re.sub(r'^(?:the|my)\s+|\s+(?:app|application)$','',name,flags=re.I)
        return name.strip(' .?!')
    if tool in DRAFT:
        match = re.search(r'\b(?:saying|containing|that says|which says|with the text)\s+(.+)$',q,re.I)
        if match:
            return match.group(1)
        return assistant.generate("Write ONLY the requested draft body, no commentary. Never claim to send it.",q,96)
    name = re.search(r'(?<![\w.])([\w-]+\.[A-Za-z0-9]{1,8})\b',q)
    if name:
        return name.group(1)
    if tool == 'read':
        return ''
    match = re.search(r'\b(?:named|called|contain(?:ing)?|files for|matching)\s+(.+)$',q,re.I)
    if match:
        return match.group(1).strip(' .?!')
    ext = re.search(r'\b(pdf|png|jpg|jpeg|csv|docx|xlsx|txt|heic|mov|mp4)s?\b',q,re.I)
    if ext:
        return ext.group(1)
    token = assistant.generate("Return just the filename keyword or extension to search for. Singular, no punctuation, no explanation.",q,12)
    return token.strip(' ."\n')


def plan(request):
    prompt, follow = split_request(request)
    # an instant rule reads the whole request, so "remind me to send the report" is a reminder, not a send
    tool = 'skill' if rules.action(request) else 'unsupported' if BLOCK.match(prompt) else tool_for(prompt)
    if tool == 'skill' and rules.action(request):
        prompt, follow = request, ''
    arg = argument(tool,prompt)
    if tool in ('files','launch','read') and (not arg or arg.lower() not in prompt.lower()):
        tool,arg = 'clarify',''
    return json.dumps(dict(tool=tool,arg=arg,then=follow if tool != follow and tool not in ('chat','clarify','skill','calc','text','play','site','unsupported') else ''))
