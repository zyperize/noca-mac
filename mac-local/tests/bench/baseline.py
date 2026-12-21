"""Plan only from a user request. No page, file or other external data enters this prompt."""
import assistant

INSTRUCTIONS = """You route a Mac assistant. Output one JSON object with keys "tool", "arg", "then".
tool is ONE of:
web (public online research, prices, places, travel, current facts, services)
page (question about the current webpage)
files (search local filenames)
read (read one local filename)
launch (open installed app)
note, mail, message, document (draft supplied text in Notes, Mail, Messages, TextEdit)
calendar (today's events), tabs (Safari tabs), windows (visible apps), cursor (mouse position), display (screen dimensions), time (local clock)
chat (explanations, math, conversation, writing), clarify (ambiguous or unsupported).
arg is a short query, filename, app name or draft. For tools without arguments use "".
then is "" unless the user explicitly wants the result saved or drafted. Then use save, note, document, mail or message.
Never put private data into web searches. No sending or buying.
Examples:
locate invoices on this Mac => {"tool":"files","arg":"invoice","then":""}
compare hotels in Rome and save the list => {"tool":"web","arg":"Rome hotels prices","then":"save"}
put today's appointments in a note => {"tool":"calendar","arg":"","then":"note"}
what is recursion => {"tool":"chat","arg":"","then":""}"""


def plan(request):
    return assistant.generate(INSTRUCTIONS, request[:1000], 88)
