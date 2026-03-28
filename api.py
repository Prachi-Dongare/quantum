from flask import Flask, request, jsonify
import pickle
import numpy as np
import re

app = Flask(__name__)

with open('scam_model.pkl', 'rb') as f:
    model = pickle.load(f)

with open('vectorizer.pkl', 'rb') as f:
    vectorizer = pickle.load(f)

# ════════════════════════════════════════════════════════════════
#  ScamShield API — Full ML output exposed
#  Returns: risk, category, confidence, scam_probability,
#           patterns_detected, model_keywords, highlighted_text,
#           reason, app
# ════════════════════════════════════════════════════════════════

# ── Pattern banks with category labels ──────────────────────────
HIGH_RISK_PATTERNS = [
    # OTP / Credentials
    (r'\b(otp|one.?time.?password|cvv|passcode)\b',
     'OTP / Credential Theft',
     'A {app} message is asking you to share an OTP or credential. Banks NEVER ask for OTPs over chat.'),
    (r'\bshare.{0,20}(password|pin|otp)\b',
     'OTP / Credential Theft',
     'Someone on {app} is asking you to share your password or PIN. This is a credential theft attempt.'),
    (r'\benter.{0,20}(otp|pin|password)\b',
     'Phishing',
     'A {app} message is prompting you to enter your OTP or PIN — likely a phishing attempt.'),
    # Bank / Account threats
    (r'\b(sbi|hdfc|icici|axis|kotak|pnb|boi|canara|union bank).{0,40}(block|suspend|deactivat|clos|verif)\b',
     'Bank Impersonation',
     'This {app} message claims your bank account is at risk. Real banks never contact you via {app}.'),
    (r'\b(account|card).{0,20}(block|suspend|deactivat|clos|frozen)\b',
     'Account Threat',
     'A {app} message is threatening to block your account. This is social engineering — do not respond.'),
    # KYC
    (r'\b(kyc|re.?kyc).{0,30}(update|verif|complet|pending|expire)\b',
     'KYC Fraud',
     'This {app} message requests KYC completion. Scammers use fake KYC to steal your identity.'),
    # Money transfer
    (r'\b(send|transfer|bhej|bhejo|deposit).{0,30}(\d[\d,]*\s*(rs|rupee|inr|₹|paisa|k|lakh))\b',
     'Money Transfer Demand',
     'Someone on {app} is demanding a money transfer. Never send money under pressure.'),
    (r'₹\s*\d[\d,]*',
     'Suspicious Payment',
     'This {app} message contains a suspicious money amount. Verify the sender before any payment.'),
    (r'\b\d[\d,]*\s*(rs|rupees?|inr)\b',
     'Suspicious Payment',
     'A {app} message references a specific sum of money suspiciously. Do not transfer funds.'),
    # UPI
    (r'\b(paytm|gpay|phonepe|upi|neft|imps|rtgs).{0,30}(send|pay|transfer|karo|kare|do)\b',
     'UPI Scam',
     'This {app} message is pressuring you to make a UPI payment urgently.'),
    # Legal threats
    (r'\b(arrest|police|court|legal action|warrant|case filed).{0,60}(pay|send|transfer|call)\b',
     'Legal Threat Scam',
     'This {app} message threatens arrest or legal action to scare you into paying. No real authority operates this way.'),
    # Urgency
    (r'\b(immediately|turant|abhi|jaldi|asap|urgently).{0,30}(pay|send|call|verif|share)\b',
     'Urgency Manipulation',
     'Extreme urgency on {app} to get you to act without thinking. Legitimate services are never this urgent.'),
    (r'\b(last chance|final warning|account will be|service will be).{0,40}(block|suspend|clos|terminat)\b',
     'Fear / Urgency',
     'Fear of losing access is being used to manipulate you on {app}. Do not respond.'),
    # Prize / Lottery
    (r'\b(congratulations|congrats|you.?ve won|you are selected|lucky winner)\b',
     'Lottery / Prize Scam',
     'This {app} message claims you won a prize. You cannot win something you never entered.'),
    (r'\b(prize|lottery|reward|gift card|cash prize|free iphone|free laptop).{0,30}(claim|collect|win|send|pay)\b',
     'Lottery / Prize Scam',
     'A {app} message offers a prize in exchange for payment or details. Legitimate prizes never require upfront fees.'),
    # Malicious links
    (r'(bit\.ly|tinyurl\.com|t\.me/|rb\.gy|shorturl|ow\.ly)[\S]*',
     'Phishing Link',
     'This {app} message contains a shortened URL — used to hide malicious phishing websites. Do NOT click.'),
    (r'http[s]?://(?!www\.(google|youtube|amazon|flipkart|zomato|swiggy)\.com)\S+\.(tk|ml|ga|cf|gq|xyz|top|click|link|info)\b',
     'Phishing Link',
     'Suspicious domain in this {app} message commonly used in phishing attacks. Do NOT open.'),
    # Job / Investment scams
    (r'\b(work from home|part.?time job|earn \d+|per day earning|daily income|investment (plan|return|scheme))\b',
     'Job / Investment Scam',
     'Suspicious work-from-home or investment scheme on {app}. These are almost always fraud.'),
    (r'\b(telegram group|whatsapp group).{0,30}(earn|money|income|profit|task)\b',
     'Task-Based Fraud',
     'This {app} message recruits you into a group promising easy earnings — a task-based fraud scheme.'),
    # Email-specific
    (r'\b(verify your (account|email|identity)|confirm your (account|details|password))\b',
     'Phishing',
     'This email asks you to verify your account or identity. Legitimate services never do this via unsolicited email.'),
    (r'\b(invoice|payment (due|overdue|pending)).{0,30}(\d[\d,]*\s*(rs|usd|\$|₹|inr))\b',
     'Fake Invoice',
     'Fake invoice or overdue payment notice in this email. Verify with the company directly before paying.'),
    (r'\b(your (order|package|parcel|delivery).{0,30}(hold|stuck|pending|failed))\b',
     'Delivery Scam',
     'This email claims your delivery failed. Scammers impersonate courier services to steal payment details.'),
    (r'\b(click (here|below|the link).{0,30}(verif|confirm|update|reset|claim))\b',
     'Phishing',
     'This email asks you to click a link to verify something — the most common email phishing technique.'),
    (r'\b(password (reset|expired|expiring)).{0,20}(click|link|below|here)\b',
     'Credential Harvesting',
     'This email claims your password expired — a credential harvesting attack. Do not click.'),
    # SMS smishing
    (r'\b(recharge|cashback|refund).{0,20}(claim|get|collect).{0,20}(click|link|call)\b',
     'Smishing (SMS Phishing)',
     'This SMS offers recharge or cashback via a link or call — a smishing attack.'),
    # Instagram
    (r'\b(brand deal|collaboration|sponsor).{0,30}(send|pay|advance|fee)\b',
     'Brand Deal Scam',
     'This Instagram message offers a brand deal but demands an upfront fee. Legitimate brands never ask creators to pay.'),
    (r'\b(your account.{0,20}(reported|suspended|banned)).{0,30}(verify|click|link)\b',
     'Account Suspension Scam',
     'This Instagram message claims your account is suspended. Instagram only communicates through the official app, never DMs.'),
]

MEDIUM_RISK_PATTERNS = [
    (r'\b(call (me|us|now)|contact (us|me)).{0,20}(urgent|immediately|asap)\b',
     'Urgent Contact Request',
     'Urgent call request on {app} — verify the sender before calling any unknown number.'),
    (r'\b(free|discount|offer|deal).{0,20}(limited|today only|expires|hurry)\b',
     'Time-Limited Offer',
     'Time-limited offer on {app} designed to rush your decision. Slow down before sharing any details.'),
    (r'\b(loan|credit|emi).{0,30}(approved|offer|instant|quick)\b',
     'Loan Scam',
     'Instant loan or credit offer on {app}. Legitimate lenders never approach you unsolicited via chat.'),
    (r'\b(help me|need help).{0,30}(money|fund|transfer|send)\b',
     'Emergency Money Request',
     'Someone on {app} is asking for financial help. Verify their identity through a separate channel first.'),
    (r'\b(bitcoin|crypto|usdt|eth).{0,30}(invest|profit|earn|return)\b',
     'Crypto Scam',
     'Crypto investment opportunity on {app}. These almost always promise guaranteed returns and are scams.'),
    (r'\bclick.{0,20}link\b',
     'Suspicious Link',
     'This {app} message asks you to click a link. Verify the sender and destination before clicking.'),
    (r'\bdo not ignore\b',
     'Pressure Language',
     'Pressure language ("do not ignore") on {app}. Legitimate senders do not need to say this.'),
    (r'\bthis is not a spam\b',
     'Spam Indicator',
     'Claiming "this is not spam" on {app} is itself a common spam tactic. Be cautious.'),
    (r'\btrust me\b.{0,30}(send|pay|transfer)',
     'Social Engineering',
     'Someone on {app} asks you to trust them before sending money. Never transfer based on trust alone.'),
]

# ── Scam keyword banks for highlighting ────────────────────────
HIGHLIGHT_KEYWORDS = [
    'otp', 'password', 'pin', 'cvv', 'blocked', 'suspended', 'verify',
    'immediately', 'urgently', 'abhi', 'jaldi', 'arrest', 'police',
    'kyc', 'account', 'bank', 'sbi', 'hdfc', 'icici', 'paytm', 'gpay',
    'upi', 'send', 'transfer', 'won', 'prize', 'lottery', 'click',
    'link', 'bitcoin', 'crypto', 'invest', 'earn', 'free', 'claim',
]


def get_app_label(package_name: str) -> str:
    p = package_name.lower()
    if 'whatsapp' in p:    return 'WhatsApp'
    if 'instagram' in p:   return 'Instagram'
    if 'telegram' in p:    return 'Telegram'
    if 'gmail' in p or p.endswith('.gm'): return 'Gmail'
    if 'outlook' in p:     return 'Outlook'
    if 'yahoo' in p:       return 'Yahoo Mail'
    if 'zoho' in p:        return 'Zoho Mail'
    if 'signal' in p:      return 'Signal'
    if 'mms' in p or 'messaging' in p or 'samsung' in p: return 'SMS'
    return 'this app'


def check_rules(text: str, app_label: str):
    text_lower = text.lower()
    for (pattern, category, reason_template) in HIGH_RISK_PATTERNS:
        if re.search(pattern, text_lower):
            return 'HIGH', category, reason_template.replace('{app}', app_label)
    for (pattern, category, reason_template) in MEDIUM_RISK_PATTERNS:
        if re.search(pattern, text_lower):
            return 'MEDIUM', category, reason_template.replace('{app}', app_label)
    return None, None, None


def extract_patterns_detected(text: str) -> list:
    """Return list of matched pattern categories for display."""
    text_lower = text.lower()
    matched = []
    seen = set()
    for (pattern, category, _) in HIGH_RISK_PATTERNS + MEDIUM_RISK_PATTERNS:
        if category not in seen and re.search(pattern, text_lower):
            matched.append(category)
            seen.add(category)
    return matched[:5]  # cap at 5 for display


def extract_model_keywords(text: str, vectorizer, top_n: int = 6) -> list:
    """Extract which TF-IDF features the vectorizer found in this text."""
    try:
        vec = vectorizer.transform([text])
        feature_names = vectorizer.get_feature_names_out()
        indices = vec.nonzero()[1]
        scored = [(feature_names[i], vec[0, i]) for i in indices]
        scored.sort(key=lambda x: x[1], reverse=True)
        return [word for word, _ in scored[:top_n]]
    except Exception:
        return []


def highlight_text(text: str) -> str:
    """Return text with dangerous keywords wrapped in [KEYWORD] notation."""
    result = text
    for kw in HIGHLIGHT_KEYWORDS:
        pattern = re.compile(re.escape(kw), re.IGNORECASE)
        result = pattern.sub(lambda m: f'[{m.group().upper()}]', result)
    return result


def get_ml_category(prediction, scam_proba: float) -> str:
    """Map raw ML prediction to a human-readable category."""
    pred_str = str(prediction).lower()
    if pred_str in ['spam', 'scam', 'fraud', '1']:
        if scam_proba > 0.85:
            return 'Definite Scam'
        elif scam_proba > 0.65:
            return 'Likely Scam'
        else:
            return 'Possible Scam'
    return 'Safe'


@app.route('/analyze', methods=['POST'])
def analyze():
    data = request.get_json()
    text = data.get('text', '')
    package_name = data.get('app', 'unknown')
    app_label = get_app_label(package_name)

    if not text:
        return jsonify({'error': 'No text provided'}), 400

    # ── STEP 1: ML model runs FIRST ─────────────────────────────
    text_vectorized = vectorizer.transform([text])
    prediction = model.predict(text_vectorized)[0]

    try:
        proba = model.predict_proba(text_vectorized)[0]
        confidence = round(float(max(proba)) * 100, 2)
        scam_proba = float(proba[1]) if len(proba) > 1 else 0.0
    except Exception:
        confidence = 100.0
        scam_proba = 1.0 if prediction == 1 else 0.0

    ml_is_high   = prediction == 1 or str(prediction).lower() in ['spam', 'scam', 'fraud']
    ml_is_medium = (not ml_is_high) and scam_proba >= 0.35

    # ── STEP 2: Rules as safety net (only when ML says LOW) ─────
    rule_risk, rule_category, rule_reason = None, None, None
    if not ml_is_high:
        rule_risk, rule_category, rule_reason = check_rules(text, app_label)

    # ── STEP 3: Final decision ───────────────────────────────────
    if ml_is_high:
        risk      = 'HIGH'
        category  = get_ml_category(prediction, scam_proba)
        reason    = f'Our AI model detected scam patterns in this {app_label} message. Do not share any personal or financial details.'
        # still run rules to enrich category
        _, enriched_cat, enriched_reason = check_rules(text, app_label)
        if enriched_cat:
            category = enriched_cat
            reason   = enriched_reason

    elif rule_risk == 'HIGH':
        risk      = 'HIGH'
        category  = rule_category
        reason    = rule_reason
        confidence = min(confidence + 20, 92.0)

    elif ml_is_medium or rule_risk == 'MEDIUM':
        risk      = 'MEDIUM'
        category  = rule_category if rule_category else 'Suspicious Content'
        reason    = rule_reason if rule_reason else f'This {app_label} message has some suspicious characteristics. Proceed with caution.'

    else:
        risk      = 'LOW'
        category  = 'Safe'
        reason    = f'This {app_label} message appears to be safe.'

    # ── STEP 4: Enrich output ────────────────────────────────────
    patterns_detected = extract_patterns_detected(text)
    model_keywords    = extract_model_keywords(text, vectorizer)
    highlighted       = highlight_text(text[:300])  # only highlight first 300 chars
    low_confidence    = confidence < 60.0

    return jsonify({
        'risk':               risk,
        'category':           category,
        'reason':             reason,
        'confidence':         confidence,
        'scam_probability':   round(scam_proba * 100, 2),
        'low_confidence':     low_confidence,
        'patterns_detected':  patterns_detected,
        'model_keywords':     model_keywords,
        'highlighted_text':   highlighted,
        'original_prediction': str(prediction),
        'app':                app_label,
    })


@app.route('/health', methods=['GET'])
def health():
    return jsonify({'status': 'ScamShield API is running!'})


@app.route('/test', methods=['GET'])
def test():
    tests = [
        ('com.android.messaging',  'Your SBI account is blocked. Share your OTP 482956 immediately to reactivate.'),
        ('com.whatsapp',           'Send me 5000 rs on GPay urgently bhai'),
        ('com.instagram.android',  'You are selected for our brand deal. Send 500 registration fee first.'),
        ('com.google.android.gm',  'Your invoice of 12000 is overdue. Click here to pay or face legal action.'),
        ('com.android.messaging',  'Bitcoin investment plan, 200% returns. Do not ignore.'),
        ('com.whatsapp',           'Hey are you coming to the hackathon tomorrow?'),
        ('com.android.messaging',  'Can you send me 10000 rs please'),
    ]
    results = []
    for pkg, txt in tests:
        label = get_app_label(pkg)
        vec   = vectorizer.transform([txt])
        pred  = model.predict(vec)[0]
        try:
            proba   = model.predict_proba(vec)[0]
            conf    = round(float(max(proba)) * 100, 2)
            scam_p  = round(float(proba[1]) * 100, 2) if len(proba) > 1 else 0.0
        except Exception:
            conf, scam_p = 100.0, 0.0

        rule_r, rule_cat, rule_reason = check_rules(txt, label)
        patterns = extract_patterns_detected(txt)
        keywords = extract_model_keywords(txt, vectorizer)

        results.append({
            'app':               label,
            'text':              txt[:70] + ('...' if len(txt) > 70 else ''),
            'ml_prediction':     str(pred),
            'ml_confidence':     conf,
            'scam_probability':  scam_p,
            'rule_fallback':     rule_r or 'none',
            'rule_category':     rule_cat or '—',
            'patterns_detected': patterns,
            'model_keywords':    keywords,
        })
    return jsonify(results)


if __name__ == '__main__':
    app.run(host='0.0.0.0', port=5000, debug=True)
