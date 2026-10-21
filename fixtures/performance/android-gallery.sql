-- Zygote-specialized app names can be stale in process metadata. Attribute the
-- process from its own SDK trace sections as well as its package name.
CREATE PERFETTO TABLE relo_app_processes AS
SELECT DISTINCT t.upid FROM slice s
JOIN thread_track tt ON s.track_id = tt.id
JOIN thread t USING (utid)
WHERE s.name GLOB 'ReloLayout.*'
UNION SELECT upid FROM process WHERE name = 'com.relo_ui.examples';

-- Whole diagnostic workload, including startup and interactions. Normalize
-- per-frame names so percentiles aggregate samples rather than frame IDs.
WITH samples AS (
  SELECT p.name AS process_name, t.name AS thread_name,
    CASE
      WHEN s.name GLOB 'Choreographer#doFrame*' THEN 'Choreographer#doFrame'
      WHEN s.name GLOB 'DrawFrames *' THEN 'DrawFrames'
      ELSE s.name
    END AS operation,
    s.dur
  FROM slice s
  JOIN thread_track tt ON s.track_id = tt.id
  JOIN thread t USING (utid)
  JOIN process p USING (upid)
  WHERE p.upid IN (SELECT upid FROM relo_app_processes) AND s.dur >= 0
    AND (t.tid = p.pid OR t.name = 'RenderThread')
)
SELECT process_name, thread_name, operation, count(*) AS samples,
  round(percentile(dur, 95) / 1e6, 3) AS p95_ms,
  round(max(dur) / 1e6, 3) AS max_ms
FROM samples
GROUP BY process_name, thread_name, operation
HAVING count(*) >= 20
ORDER BY p95_ms DESC
LIMIT 30;

SELECT p.name, f.jank_type, count(*) AS frames,
  round(percentile(f.dur, 95) / 1e6, 3) AS p95_ms
FROM actual_frame_timeline_slice f
JOIN process p USING (upid)
WHERE p.upid IN (SELECT upid FROM relo_app_processes) AND f.dur >= 0
GROUP BY p.name, f.jank_type;

SELECT t.name, s.state, count(*) AS intervals,
  round(sum(s.dur) / 1e6, 3) AS total_ms,
  round(max(s.dur) / 1e6, 3) AS max_ms
FROM thread_state s
JOIN thread t USING (utid)
JOIN process p USING (upid)
WHERE p.upid IN (SELECT upid FROM relo_app_processes) AND s.dur >= 0
  AND (t.tid = p.pid OR t.name = 'RenderThread')
GROUP BY t.name, s.state;

-- Per-interaction layout phases, separate from startup and steady scrolling.
WITH actions AS (
  SELECT parent.id, child.name AS operation, sum(child.dur) AS dur
  FROM slice parent JOIN slice child ON parent.track_id = child.track_id
    AND child.ts >= parent.ts AND child.ts + child.dur <= parent.ts + parent.dur
  WHERE parent.name = 'ReloBenchmark.layout.calendar'
    AND child.name GLOB 'ReloLayout.*' AND child.dur >= 0
  GROUP BY parent.id, child.name
)
SELECT operation, count(*) AS interactions,
  round(percentile(dur, 95) / 1e6, 3) AS p95_ms,
  round(max(dur) / 1e6, 3) AS max_ms
FROM actions GROUP BY operation ORDER BY p95_ms DESC;
