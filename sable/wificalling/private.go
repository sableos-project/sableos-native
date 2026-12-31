package main

import (
	"context"
	"log/slog"
	"regexp"
)

// What must not reach a log that someone may share: numbers of phones, SIMs
// and devices, addresses, and keys.
var secrets = []struct {
	is *regexp.Regexp
	as string
}{
	{regexp.MustCompile(`(?i)\b(?:sip|sips|tel|urn):[^\s"<>;,]+`), "<address>"},
	{regexp.MustCompile(`[^\s"<>@=]+@[^\s"<>;,]+`), "<address>"},
	{regexp.MustCompile(`\b\d{1,3}(?:\.\d{1,3}){3}\b`), "<ip>"},
	{regexp.MustCompile(`(?i)\b(?:[0-9a-f]{1,4}:){2,7}(?::?[0-9a-f]{1,4}|:)?|(?i)::[0-9a-f:]+`), "<ip>"},
	{regexp.MustCompile(`(?i)\b[0-9a-f]{16,}\b`), "<hex>"},
	{regexp.MustCompile(`\d[\d-]{4,}\d`), "<number>"},
}

func private(text string) string {
	for _, secret := range secrets {
		text = secret.is.ReplaceAllString(text, secret.as)
	}
	return text
}

// privateLog hides them from every message, whoever wrote it.
type privateLog struct{ slog.Handler }

func (l privateLog) Handle(ctx context.Context, record slog.Record) error {
	clean := slog.NewRecord(record.Time, record.Level, private(record.Message), record.PC)
	record.Attrs(func(attr slog.Attr) bool {
		clean.AddAttrs(privateAttr(attr))
		return true
	})
	return l.Handler.Handle(ctx, clean)
}

func (l privateLog) WithAttrs(attrs []slog.Attr) slog.Handler {
	clean := make([]slog.Attr, len(attrs))
	for i, attr := range attrs {
		clean[i] = privateAttr(attr)
	}
	return privateLog{l.Handler.WithAttrs(clean)}
}

func (l privateLog) WithGroup(name string) slog.Handler { return privateLog{l.Handler.WithGroup(name)} }

func privateAttr(attr slog.Attr) slog.Attr {
	value := attr.Value.Resolve()
	switch value.Kind() {
	case slog.KindBool, slog.KindDuration, slog.KindTime:
		return slog.Attr{Key: attr.Key, Value: value}
	case slog.KindGroup:
		var clean []slog.Attr
		for _, inner := range value.Group() {
			clean = append(clean, privateAttr(inner))
		}
		return slog.Attr{Key: attr.Key, Value: slog.GroupValue(clean...)}
	}
	return slog.String(attr.Key, private(value.String()))
}
