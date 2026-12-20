-- Uncomment the next line ONLY if lead_events already exists from an earlier run:
-- DROP TABLE IF EXISTS public.lead_events;

CREATE TABLE IF NOT EXISTS public.lead_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  source_key TEXT NOT NULL CHECK (btrim(source_key) <> ''),
  source_event_id TEXT NOT NULL CHECK (btrim(source_event_id) <> ''),
  event_key TEXT GENERATED ALWAYS AS (
    length(source_key)::text || ':' || source_key || ':' || source_event_id
  ) STORED,
  status TEXT NOT NULL DEFAULT 'queued' CHECK (
    status IN ('queued', 'processing', 'delivered', 'retry_wait', 'needs_attention', 'rejected')
  ),
  lead_name TEXT,
  lead_phone TEXT,
  lead_email TEXT,
  campaign TEXT,
  raw_payload JSONB NOT NULL,
  retry_count INTEGER NOT NULL DEFAULT 0 CHECK (retry_count >= 0),
  max_retries INTEGER NOT NULL DEFAULT 3 CHECK (max_retries >= 0),
  next_retry_at TIMESTAMPTZ,
  processing_started_at TIMESTAMPTZ,
  delivered_at TIMESTAMPTZ,
  last_error TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT uq_source_event UNIQUE (source_key, source_event_id),
  CONSTRAINT uq_event_key UNIQUE (event_key)
);

CREATE INDEX IF NOT EXISTS idx_lead_events_recovery
  ON public.lead_events (status, next_retry_at, processing_started_at);

CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_lead_events_updated_at ON public.lead_events;
CREATE TRIGGER trg_lead_events_updated_at
  BEFORE UPDATE ON public.lead_events
  FOR EACH ROW
  EXECUTE FUNCTION public.set_updated_at();

ALTER TABLE public.lead_events ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.lead_events FROM anon, authenticated;

GRANT USAGE ON SCHEMA public TO service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.lead_events TO service_role;

REVOKE EXECUTE ON FUNCTION public.set_updated_at()
FROM PUBLIC, anon, authenticated;