import os
import re
import string
import pickle
import pandas as pd
import numpy as np

from sklearn.model_selection import train_test_split
from sklearn.feature_extraction.text import TfidfVectorizer
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import classification_report, accuracy_score


LABEL_MAP = {
    0: "Safe",
    1: "Phishing_Spam",
    2: "Digital_Arrest",
    3: "Job_Scam",
    4: "Investment_Scam",
}

TARGET_PER_CLASS = 8000


def clean_text(text):
    text = str(text).lower()
    text = re.sub(r"http\S+|www\S+", " url ", text)
    text = re.sub(r"\d+", " num ", text)
    text = text.translate(str.maketrans("", "", string.punctuation))
    text = re.sub(r"\s+", " ", text).strip()
    return text


def balance_dataset(df, target=TARGET_PER_CLASS):
    frames = []

    for label in df["label"].unique():
        subset = df[df["label"] == label]

        if len(subset) >= target:
            subset = subset.sample(target, random_state=42)
        else:
            extra = subset.sample(target - len(subset), replace=True, random_state=42)
            subset = pd.concat([subset, extra])

        frames.append(subset)

    df = pd.concat(frames).sample(frac=1, random_state=42).reset_index(drop=True)
    return df


def load_generated():
    path = "data/processed/scam_dataset.csv"

    if not os.path.exists(path):
        raise FileNotFoundError("Run generate_large_dataset.py first")

    df = pd.read_csv(path)[["text", "label"]].dropna()
    df["label"] = df["label"].astype(int)
    return df


def load_real():
    frames = []

    if os.path.exists("spam.csv"):
        sms = pd.read_csv("spam.csv", encoding="latin-1")[["v1", "v2"]]
        sms.columns = ["label_name", "text"]
        sms["label"] = sms["label_name"].map({"ham": 0, "spam": 1})
        frames.append(sms[["text", "label"]])

    if os.path.exists("phishing_email.csv"):
        ph = pd.read_csv("phishing_email.csv")[["text_combined"]].dropna()
        ph.columns = ["text"]
        ph["label"] = 1
        frames.append(ph)

    if os.path.exists("digital_arrest.csv"):
        da = pd.read_csv("digital_arrest.csv")[["text"]]
        da["label"] = 2
        frames.append(da)

    if os.path.exists("job_scam.csv"):
        js = pd.read_csv("job_scam.csv")[["text"]]
        js["label"] = 3
        frames.append(js)

    if os.path.exists("investment_scam.csv"):
        iv = pd.read_csv("investment_scam.csv")[["text"]]
        iv["label"] = 4
        frames.append(iv)

    return pd.concat(frames) if frames else pd.DataFrame()


def train():
    generated = load_generated()
    real = load_real()

    df = pd.concat([generated, real]) if not real.empty else generated

    df["text"] = df["text"].apply(clean_text)
    df = df[df["text"].str.len() > 3]

    df = balance_dataset(df)

    X_train, X_test, y_train, y_test = train_test_split(
        df["text"], df["label"],
        test_size=0.2,
        stratify=df["label"],
        random_state=42
    )

    vectorizer = TfidfVectorizer(
        max_features=20000,
        ngram_range=(1, 2),
        min_df=3
    )

    X_train_vec = vectorizer.fit_transform(X_train)
    X_test_vec = vectorizer.transform(X_test)

    model = LogisticRegression(
        max_iter=2000,
        class_weight="balanced",
        random_state=42
    )

    model.fit(X_train_vec, y_train)

    y_pred = model.predict(X_test_vec)

    print("\nAccuracy:", accuracy_score(y_test, y_pred))
    print("\n", classification_report(y_test, y_pred))

    pickle.dump(model, open("scam_model.pkl", "wb"))
    pickle.dump(vectorizer, open("vectorizer.pkl", "wb"))
    pickle.dump(LABEL_MAP, open("label_map.pkl", "wb"))


if __name__ == "__main__":
    train()