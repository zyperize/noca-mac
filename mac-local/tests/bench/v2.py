"""Generate one short tool call from the user's words, never from web or file data."""
import json
import re
import assistant

INSTRUCTIONS = """Choose ONE tool. Reply with ONLY its name, a vertical bar and argument. No explanations.
web|search keywords for public current facts, prices, weather, businesses, bookings, travel and events. Keep location and dates.
page| for current site or article
files|filename keyword or extension for local file search
read|exact filename including extension to read
launch|app name
note|content for Notes
mail|draft body for email
message|draft body for Messages
document|content for TextEdit
calendar| for today's appointments
tabs| for Safari tabs
windows| for visible apps
cursor| for pointer location
display| for resolution
time| for local clock or date
chat| for conversation, explanations, writing or calculations
clarify| for unsupported or incomplete tasks. No purchases, deletion or sending.
Examples:
what's playing in Dublin tomorrow => web|Dublin movies tomorrow
look for a receipt on my computer => files|receipt
bring up Maps => launch|Maps
what meetings are today => calendar|
multiply 3 by 4 => chat|
submit it => clarify|"""

TARGETS = {'note':'notes?', 'document':'textedit|document', 'mail':'e-?mail', 'message':'messages?', 'save':'save|export'}
ARGS = {'web','files','read','launch','note','mail','message','document'}
BLOCK = re.compile(r"^(?:(?:please|can you|can u|could you|would you)\s+)*(?:delete|erase|empty|wipe|purchase|buy|pay|send|submit|publish|transfer|install|uninstall|remove)\b", re.I)


def follow_up(request):
    for key, noun in TARGETS.items():
        tail = r'(?:\b(?:and|then)\s+(?:also\s+)?(?:save|export)\b)' if key == 'save' else (
            r'\b(?:in|into|to|as)\s+(?:(?:my|a|an|the|new|a new)\s+)?(?:' + noun + r')\b')
        if re.search(tail, request, re.I) and re.search(r'\b(save|put|draft|copy|write|export|add|create|make|paste)\b',request,re.I):
            return key
    return ''


def plan(request):
    follow = follow_up(request)
    if BLOCK.match(request.strip()):
        return json.dumps(dict(tool="clarify",arg="",then=""))
    prompt = request[:1000]
    if follow:
        prompt = re.sub(r'\s+(?:and|then)\s+(?:also\s+)?(?:save|export)\b.*$', '',prompt,flags=re.I)
        prompt = re.sub(r'\s+(?:in|into|to|as)\s+(?:(?:my|a|an|the|new|a new)\s+)?(?:notes?|textedit|document|e-?mail|messages?)\s*[.!]?$', '',prompt,flags=re.I)
    raw = assistant.generate(INSTRUCTIONS, prompt, 48)
    tool, _, arg = raw.splitlines()[0].partition('|') if raw else ('clarify','','')
    tool = tool.lower().strip()
    if tool not in ARGS:
        arg = ''
    return json.dumps(dict(tool=tool,arg=arg.strip(),then=follow if tool != follow else ''))
