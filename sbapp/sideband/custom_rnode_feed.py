# Custom RNode OLED Feed helper for Sideband Custom
# Sends compact NomadNet/LXMF status to Custom RNode Firmware via KISS command 0x5A.

import RNS

FEND = 0xC0
FESC = 0xDB
TFEND = 0xDC
TFESC = 0xDD
CMD_CUSTOM_FEED = 0x5A


def _kiss_escape(data: bytes) -> bytes:
    out = bytearray()
    for b in data:
        if b == FEND:
            out.append(FESC)
            out.append(TFEND)
        elif b == FESC:
            out.append(FESC)
            out.append(TFESC)
        else:
            out.append(b)
    return bytes(out)


def _ascii_clean(text: str, max_len: int) -> str:
    if not text:
        return ""
    cleaned = "".join(c if 32 <= ord(c) < 127 and c != "|" else " " for c in str(text))
    cleaned = " ".join(cleaned.split())
    return cleaned[:max_len]


def push_feed_to_rnode(core, message=None):
    try:
        # 1. Peer count from Reticulum path table
        peers = len(getattr(RNS.Transport, "path_table", {}) or {})

        # 2. Unread count (best-effort)
        unread = 1 if message is not None else 0
        try:
            if hasattr(core, "unread_conversations"):
                unread = len(core.unread_conversations)
        except Exception:
            pass

        # 3. Sender name & preview
        sender = "-"
        preview = ""
        if message is not None:
            try:
                src_hash = getattr(message, "source_hash", None)
                if src_hash is not None:
                    name = None
                    if hasattr(core, "display_name_for"):
                        name = core.display_name_for(src_hash)
                    sender = _ascii_clean(name, 10) if name else RNS.prettyhexrep(src_hash)[1:9]
            except Exception:
                sender = "Peer"

            try:
                content = message.content_as_string() if hasattr(message, "content_as_string") else ""
                preview = _ascii_clean(content, 30)
            except Exception:
                preview = ""

        payload = f"{unread}|{peers}|{sender}|{preview}\n".encode("ascii", errors="ignore")
        frame = bytes([FEND, CMD_CUSTOM_FEED]) + _kiss_escape(payload) + bytes([FEND])

        # 4. Send to all active RNode interfaces (USB, BLE/BT, TCP/WiFi)
        for iface in getattr(RNS.Transport, "interfaces", []) or []:
            if "RNode" not in type(iface).__name__:
                continue
            try:
                if hasattr(iface, "write") and callable(iface.write):
                    iface.write(frame)
                elif hasattr(iface, "serial") and iface.serial is not None:
                    iface.serial.write(frame)
            except Exception:
                pass
    except Exception:
        pass
