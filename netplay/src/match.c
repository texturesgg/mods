/* SPDX-License-Identifier: GPL-3.0-or-later */
/* A match with the other games, with rollback.
 *
 *   - Start: every game loads the same match (session.c agreed on it), and
 *     each holds its first frame until a packet of the match has come on each
 *     of its links, so all start together.
 *   - Every frame of the match, this game's input goes out delay frames ahead
 *     of the frame it plays on. A joiner sends its own to the host; the host
 *     sends each joiner everyone else's, its own and the other joiners'. Each
 *     packet carries every input the other end hasn't acknowledged, so a lost
 *     packet costs nothing but time.
 *   - This game's input is the controller this person holds, whichever port
 *     it's in (the "controller" setting), played in this side's port: side 0
 *     plays the match's first human port, side 1 the second, and so on. Ports
 *     nobody plays read as empty on every machine.
 *   - pad_read gives each frame every side's input: this game's, and each
 *     other side's if it has arrived, else a guess (the last one that did).
 *     The guess used is kept; when the real input arrives and differs, the
 *     advance event rolls back to that frame (tgg_rollback) and the frames
 *     since run again on what's now known.
 *   - A frame is confirmed once every side's input is known and it has run on
 *     them (tgg_rollback_confirm). Packets carry the checksum of the newest
 *     confirmed frame; joiners compare theirs with the host's, and the host
 *     with each joiner's. The first frame that differs is a desync, which is
 *     logged.
 *   - The game holds a frame (advance's hold) when running it would guess
 *     further ahead than it can roll back, and now and then when it is ahead
 *     of a game it talks to, so all run at the same pace.
 *   - After the match, the inputs go on until every link has them all, since
 *     a game can't leave the match before it has. */
#include "internal.h"
#include "netplay.h"
#include "ui.h"

#include "tgg/draw.h"
#include "tgg/events.h"
#include "tgg/game/events.h"
#include "tgg/player.h"
#include "tgg/rollback.h"
#include "tgg/screen.h"
#include "tgg/session.h"

#include <dolphin/pad.h>
#include <melee/ft/forward.h>
#include <melee/mn/types.h>
#include <melee/pl/player.h>
#include <sysdolphin/baselib/controller.h>
#include <sysdolphin/baselib/random.h>

#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Frames of input kept, as a ring */
#define HIST 1024
#define SUMS 1024
/* How long a match waits for the other games before it gives up */
#define SILENCE_MS 10000

typedef struct Slot {
    int frame; /* the frame it holds, or -1 */
    WireInput in;
} Slot;

static struct {
    uint32_t number;  /* 0: none yet */
    int pending;      /* set up for, its match_setup hasn't come */
    int live;         /* its frames are running */
    int over;         /* it ended */
    int ended_now;    /* it ended, and no frame has run since */
    int next;         /* a tied match's sudden death follows: it starts once
                       * every link has this match's inputs (next_ready) */
    uint32_t next_hash;
    int next_seen[NET_PEERS]; /* a packet of the sudden death came on the link */
    int abandoned;    /* the session ended during it: no more holding */
    int reported;     /* its summary is in the log */
    uint32_t seed;
    int active_count;         /* active human players in this match */
    int port_of_side[SIDES];  /* each session side's controller port (0..3), or -1 if spectating */
    int playing;              /* nonzero if this game plays an active port */
    int controller;   /* the port of this person's controller, or -1 */
    uint32_t hash;    /* this game's match setup */
    int link_in[NET_PEERS]; /* a packet of this match came on the link */

    /* Inputs by side and frame; this game's own are in[ss.side] */
    Slot in[SIDES][HIST];
    int last[SIDES];        /* every frame up to it has the side's input */
    Slot used[SIDES][HIST]; /* the input each frame last ran on, guessed or not */
    int rollback_to;  /* the oldest frame that ran on a wrong guess, or INT_MAX */
    int acked[NET_PEERS][SIDES]; /* the newest frame of each side's input each link has */
    int link_frame[NET_PEERS];   /* each link's next frame, as last heard */
    double link_frame_ms[NET_PEERS];
    int confirmed;
    int sum_ready;    /* the newest frame confirmed and run as confirmed */
    int last_sync_hold;
    double started_ms;

    /* Checksums each link sent, by frame */
    struct {
        int frame;
        uint64_t sum;
    } sums[NET_PEERS][SUMS];
    int sum_newest[NET_PEERS];
    int compared_upto[NET_PEERS];

    /* What happened, for the log and the in-match HUD */
    int desync_frame;
    tgg_frame_parts blame;  /* this game's parts for desync_frame, sent on */
    int blame_ready;
    int blamed[NET_PEERS];  /* the link's parts were compared */
    unsigned desyncs, sums_compared, rollbacks, rolled_frames, max_depth, holds;
    int waiting_start;      /* frame 0 waiting for every link to reach the match */
    double wait_start_ms;
    double hold_since_ms;   /* non-zero while holding on missing remote input */
    double last_rb_ms;      /* when the latest rollback occurred */
    unsigned recent_rb_max; /* deepest rollback in the recent 2s window */
} mt;

static void reset(uint32_t number, uint32_t seed)
{
    memset(&mt, 0, sizeof mt);
    mt.number = number;
    mt.seed = seed;
    mt.pending = 1;
    mt.controller = -1;
    mt.rollback_to = INT_MAX;
    mt.confirmed = -1;
    mt.sum_ready = -1;
    mt.desync_frame = -1;
    ss.desync[0] = '\0';
    mt.last_sync_hold = -100;
    for (int s = 0; s < SIDES; s++) {
        mt.port_of_side[s] = -1;
        mt.last[s] = -1;
        for (int i = 0; i < HIST; i++) {
            mt.in[s][i].frame = mt.used[s][i].frame = -1;
        }
    }
    for (int l = 0; l < NET_PEERS; l++) {
        mt.sum_newest[l] = -1;
        mt.compared_upto[l] = -1;
        for (int s = 0; s < SIDES; s++) {
            mt.acked[l][s] = -1;
        }
        for (int i = 0; i < SUMS; i++) {
            mt.sums[l][i].frame = -1;
        }
    }
}

static Slot* at(Slot* ring, int frame)
{
    return &ring[(unsigned) frame % HIST];
}

static int have(Slot* ring, int frame)
{
    return frame >= 0 && at(ring, frame)->frame == frame;
}

static void put(Slot* ring, int frame, const WireInput* in)
{
    Slot* s = at(ring, frame);
    s->frame = frame;
    s->in = *in;
}

static int side_active(int s)
{
    return s >= 0 && s < ss.players && mt.port_of_side[s] >= 0;
}

/* Whether link `link` carries an active player's inputs to/from this game */
static int link_carries_active(int link)
{
    return ss.side == 0 ? side_active(link_side(link)) : 1;
}

int match_resolve_seats(const tgg_match* data, int session_players, int port_of_side[SIDES])
{
    for (int s = 0; s < SIDES; s++) {
        port_of_side[s] = -1;
    }
    if (data == NULL || session_players < 1 || session_players > SIDES) {
        return -1;
    }
    int humans = 0;
    int has_explicit = 0;
    for (int i = 0; i < 4; i++) {
        if (tgg_match_player(data, i) == TGG_PLAYER_HUMAN) {
            humans++;
            if (tgg_match_player_side(data, i) >= 0) {
                has_explicit = 1;
            }
        }
    }
    if (humans <= 0 || humans > session_players) {
        return -1;
    }
    if (has_explicit) {
        for (int i = 0; i < 4; i++) {
            if (tgg_match_player(data, i) != TGG_PLAYER_HUMAN) {
                continue;
            }
            const int side = tgg_match_player_side(data, i);
            if (side < 0 || side >= session_players || port_of_side[side] >= 0) {
                return -1;
            }
            port_of_side[side] = i;
        }
    } else {
        int s = 0;
        for (int i = 0; i < 4; i++) {
            if (tgg_match_player(data, i) == TGG_PLAYER_HUMAN) {
                port_of_side[s++] = i;
            }
        }
    }
    return humans;
}

int match_begin(uint32_t number, uint32_t seed, const tgg_match* data)
{
    reset(number, seed);
    mt.active_count = match_resolve_seats(data, ss.players, mt.port_of_side);
    if (mt.active_count < 1) {
        return -1;
    }
    mt.playing = side_active(ss.side);
    if (tgg_screen_play_match(data) != 0) {
        return -1;
    }
    ss.state = NETPLAY_PLAYING;
    mt.started_ms = net_now_ms();
    if (mt.playing) {
        tgg_log("match %u: %d active / %d games, side %d plays port %d", number, mt.active_count,
                ss.players, ss.side, mt.port_of_side[ss.side] + 1);
    } else {
        tgg_log("match %u: %d active / %d games, side %d spectates", number, mt.active_count,
                ss.players, ss.side);
    }
    return 0;
}

void match_expect_boot(void)
{
    reset(1, 0);
}

void match_expect(uint32_t number, uint32_t seed, const tgg_match* data)
{
    reset(number, seed);
    mt.active_count = match_resolve_seats(data, ss.players, mt.port_of_side);
    mt.playing = side_active(ss.side);
    ss.state = NETPLAY_PLAYING;
    if (mt.playing) {
        tgg_log("match %u: %d active / %d games, side %d plays port %d (from the game's menus)",
                number, mt.active_count, ss.players, ss.side, mt.port_of_side[ss.side] + 1);
    } else {
        tgg_log("match %u: %d active / %d games, side %d spectates (from the game's menus)",
                number, mt.active_count, ss.players, ss.side);
    }
}

/* The boot's match: side s plays port s + 1, or as TGG_NETPLAY_PLAYERS
 * ("1,3,4") or the replay say */
static void boot_ports(void)
{
    mt.active_count = ss.players;
    for (int s = 0; s < SIDES; s++) {
        mt.port_of_side[s] = s < ss.players ? s : -1;
    }
    if (ss.replay) {
        mt.port_of_side[0] = replaytest_port(0);
        mt.port_of_side[1] = replaytest_port(1);
        mt.playing = side_active(ss.side);
        return;
    }
    const char* players = getenv("TGG_NETPLAY_PLAYERS");
    int p[SIDES] = { 0 };
    if (players != NULL && sscanf(players, "%d,%d,%d,%d", &p[0], &p[1], &p[2], &p[3]) >= 2) {
        for (int s = 0; s < ss.players; s++) {
            if (p[s] >= 1 && p[s] <= 4) {
                mt.port_of_side[s] = p[s] - 1;
            }
        }
    }
    mt.playing = side_active(ss.side);
}

uint32_t match_number(void)
{
    return mt.number;
}

uint32_t match_seed(void)
{
    return mt.seed;
}

void match_input_acks(int32_t out[SIDES])
{
    for (int s = 0; s < SIDES; s++) {
        out[s] = side_active(s) ? mt.last[s] : -1;
    }
}

/* Whether link `link` needs side `side`'s inputs from this game: an active
 * joiner sends its own to the host, and the host sends every active side's
 * inputs to every other link (active joiners and spectators alike). */
static int link_needs(int link, int side)
{
    if (!side_active(side) || side == link_side(link)) {
        return 0;
    }
    return ss.side == 0 || side == ss.side;
}

/* ---- Desyncs */

static uint32_t id_hash(const char* id)
{
    uint32_t h = 0x811c9dc5u;
    for (; *id != '\0'; id++) {
        h = (h ^ (uint8_t) *id) * 0x01000193u;
    }
    return h;
}

/* A link's checksum parts for the frame its game first differed on, against
 * this game's: says what differs, a mod by its id */
static void blame(int link, const WireInputs* in)
{
    static const char* const parts[TGG_FRAME_PARTS - 1] = { "the frame counter", "the RNG",
                                                            "the fighters", "the items" };
    tgg_frame_parts ours;
    if (tgg_frame_checksum_parts(in->blame.frame, &ours) != 0) {
        return;
    }
    mt.blamed[link] = 1;
    char what[200] = "";
    size_t n = 0;
#define ADD(...)                                                                                   \
    do {                                                                                           \
        if (n < sizeof what) {                                                                     \
            n += (size_t) snprintf(what + n, sizeof what - n, "%s", n > 0 ? ", " : "");            \
        }                                                                                          \
        if (n < sizeof what) {                                                                     \
            n += (size_t) snprintf(what + n, sizeof what - n, __VA_ARGS__);                        \
        }                                                                                          \
    } while (0)
    for (int i = 0; i < TGG_FRAME_PARTS - 1; i++) {
        if (ours.part[i] != in->blame.part[i]) {
            ADD("%s", parts[i]);
        }
    }
    for (int i = 0; i < ours.mods; i++) {
        const uint32_t id = id_hash(ours.mod_id[i]);
        int j = 0;
        while (j < in->blame.mods && in->blame.mod_id[j] != id) {
            j++;
        }
        if (j == in->blame.mods) {
            ADD("%s's state (only here)", ours.mod_id[i]);
        } else if (in->blame.mod_sum[j] != ours.mod_sum[i]) {
            ADD("%s's state", ours.mod_id[i]);
        }
    }
    if (n == 0 && ours.part[TGG_FRAME_PARTS - 1] != in->blame.part[TGG_FRAME_PARTS - 1]) {
        ADD("a mod's state");
    }
#undef ADD
    if (n == 0) {
        return;
    }
    tgg_log("desync: frame %d differs from side %d in %s", in->blame.frame, link_side(link),
            what);
    char diff[200];
    session_display_difference(link, diff, sizeof diff);
    if (diff[0] == '\0') {
        snprintf(ss.desync, sizeof ss.desync, "The games stopped matching because %s differed.", what);
    }
}

/* ---- Sending */

static void send_inputs(int link)
{
    WirePacket p;
    memset(&p, 0, sizeof p);
    p.type = WIRE_INPUT;
    WireInputs* in = &p.u.inputs;
    in->number = mt.number;
    if (mt.live && !mt.over) {
        if (mt.playing || ss.side != 0) {
            in->frame = tgg_frame();
        } else {
            /* Host is spectating: relay the slowest other active peer's
             * estimated frame so active joiners can still pace each other. */
            const double frame_ms = 1000.0 / 60.0;
            const double now_ms = net_now_ms();
            double slowest = 1e18;
            for (int l = 0; l < net_peers(); l++) {
                if (l == link || !ss.link[l].greeted || !side_active(link_side(l)) ||
                    mt.link_frame[l] <= 0)
                {
                    continue;
                }
                const double est = mt.link_frame[l] +
                                   ((now_ms - mt.link_frame_ms[l]) + ss.link[l].rtt_ms / 2) /
                                       frame_ms;
                if (est < slowest) {
                    slowest = est;
                }
            }
            in->frame = slowest < 1e17 ? (int32_t) slowest : -1;
        }
    } else {
        in->frame = -1;
    }
    in->match = mt.hash;
    /* The newest frame confirmed before this advance: a rollback asked for in
     * this one hasn't run yet, so a frame confirmed now may still change */
    in->sum_frame = -1;
    uint64_t sum;
    if (mt.sum_ready >= 0 && tgg_frame_checksum(mt.sum_ready, &sum) == 0) {
        in->sum_frame = mt.sum_ready;
        in->sum = sum;
    }
    /* After a desync, this game's parts of its first frame, in place of some
     * of the inputs */
    int budget = WIRE_MAX_INPUTS;
    in->blame.frame = -1;
    if (mt.blame_ready) {
        in->blame.frame = mt.desync_frame;
        memcpy(in->blame.part, mt.blame.part, sizeof in->blame.part);
        in->blame.mods = (uint8_t) mt.blame.mods;
        for (int i = 0; i < mt.blame.mods; i++) {
            in->blame.mod_id[i] = id_hash(mt.blame.mod_id[i]);
            in->blame.mod_sum[i] = mt.blame.mod_sum[i];
        }
        budget -= (WIRE_BLAME_BYTES(mt.blame.mods) + WIRE_INPUT_BYTES - 1) / WIRE_INPUT_BYTES;
    }
    in->ping = session_clock();
    in->pong = ss.link[link].peer_ping;
    in->pong_age = session_pong_age(link);
    match_input_acks(in->ack);
    /* Each side's inputs the link hasn't acknowledged, oldest first, a share
     * of the packet each */
    int sides = 0;
    for (int s = 0; s < ss.players; s++) {
        sides += link_needs(link, s);
    }
    const int share = sides > 0 ? budget / sides : 0;
    int total = 0;
    for (int s = 0; s < ss.players && in->runs < WIRE_MAX_RUNS; s++) {
        if (!link_needs(link, s)) {
            continue;
        }
        const int first = mt.acked[link][s] + 1 > 0 ? mt.acked[link][s] + 1 : 0;
        int count = 0;
        for (int f = first; f <= mt.last[s] && count < share; f++) {
            if (!have(mt.in[s], f)) {
                break;
            }
            in->inputs[total + count++] = at(mt.in[s], f)->in;
        }
        if (count > 0) {
            in->run[in->runs].side = (uint8_t) s;
            in->run[in->runs].first = first;
            in->run[in->runs].count = (uint8_t) count;
            in->runs++;
            total += count;
        }
    }
    session_send_packet(link, &p);
}

static void send_all_inputs(void)
{
    for (int l = 0; l < net_peers(); l++) {
        if (ss.link[l].greeted) {
            send_inputs(l);
        }
    }
}

/* ---- Receiving */

void match_got_ack(int link, uint32_t number, const int32_t ack[SIDES])
{
    if (number != mt.number) {
        return;
    }
    for (int s = 0; s < SIDES; s++) {
        if (ack[s] > mt.acked[link][s]) {
            mt.acked[link][s] = ack[s];
        }
    }
}

void match_got_inputs(int link, const WireInputs* in)
{
    session_got_ping(link, in->ping);
    session_got_pong(link, in->pong, in->pong_age);
    if (mt.next && in->number == mt.number + 1) {
        /* That game is in the sudden death: it had all of this match's inputs */
        mt.next_seen[link] = 1;
        return;
    }
    if (in->number != mt.number || mt.number == 0) {
        return;
    }
    mt.link_in[link] = 1;
    if (in->match != 0 && mt.hash != 0 && in->match != mt.hash) {
        session_fail("The games set up different matches.");
        return;
    }
    match_got_ack(link, in->number, in->ack);
    if (in->frame > mt.link_frame[link]) {
        mt.link_frame[link] = in->frame;
        mt.link_frame_ms[link] = net_now_ms();
    }
    int next = 0;
    for (int r = 0; r < in->runs; r++) {
        const WireRun* run = &in->run[r];
        const int s = run->side;
        const int from = next;
        next += run->count;
        /* The host takes each active joiner's own inputs; a joiner, all active sides' */
        if (!side_active(s) || s == ss.side || (ss.side == 0 && s != link_side(link))) {
            continue;
        }
        for (int i = 0; i < run->count; i++) {
            const int f = run->first + i;
            if (f <= mt.last[s] || have(mt.in[s], f)) {
                continue;
            }
            const WireInput* got = &in->inputs[from + i];
            put(mt.in[s], f, got);
            /* A frame that ran on a guess, and the guess was wrong */
            if (have(mt.used[s], f) && !wire_same(&at(mt.used[s], f)->in, got) &&
                f < mt.rollback_to)
            {
                mt.rollback_to = f;
            }
        }
        while (have(mt.in[s], mt.last[s] + 1)) {
            mt.last[s]++;
        }
    }
    if (in->blame.frame >= 0 && !mt.blamed[link]) {
        blame(link, in);
    }
    if (in->sum_frame >= 0) {
        mt.sums[link][(unsigned) in->sum_frame % SUMS].frame = in->sum_frame;
        mt.sums[link][(unsigned) in->sum_frame % SUMS].sum = in->sum;
        if (in->sum_frame > mt.sum_newest[link]) {
            mt.sum_newest[link] = in->sum_frame;
        }
    }
}

/* Compares each link's checksums with ours, for frames confirmed here before
 * this advance (a rollback asked for now hasn't run yet). A link sends one
 * frame's checksum per packet, the newest it has settled; frames it hasn't
 * sent yet wait for it. */
static void compare_sums(int confirmed)
{
    for (int l = 0; l < net_peers(); l++) {
        const int upto = confirmed < mt.sum_newest[l] ? confirmed : mt.sum_newest[l];
        for (int f = mt.compared_upto[l] + 1; f <= upto; f++) {
            const int i = (unsigned) f % SUMS;
            if (mt.sums[l][i].frame != f) {
                continue;
            }
            uint64_t ours;
            if (tgg_frame_checksum(f, &ours) != 0) {
                continue;
            }
            mt.sums_compared++;
            if (ours == mt.sums[l][i].sum) {
                continue;
            }
            mt.desyncs++;
            if (mt.desync_frame >= 0) {
                continue;
            }
            mt.desync_frame = f;
            mt.blame_ready = tgg_frame_checksum_parts(f, &mt.blame) == 0;
            tgg_log("desync: frame %d's checksum is %016llx here, %016llx on side %d", f,
                    (unsigned long long) ours, (unsigned long long) mt.sums[l][i].sum,
                    link_side(l));
            char diff[200];
            session_display_difference(l, diff, sizeof diff);
            if (diff[0] != '\0') {
                tgg_log("desync: display mods only one game has, the likely cause: %s", diff);
                snprintf(ss.desync, sizeof ss.desync,
                         "The games stopped matching. Mods only one of you has: %s.", diff);
            } else {
                snprintf(ss.desync, sizeof ss.desync, "The games stopped matching.");
            }
        }
        if (upto > mt.compared_upto[l]) {
            mt.compared_upto[l] = upto;
        }
    }
}

/* ---- The frame loop */

/* This game's inputs up to frame `upto` that the controller doesn't give:
 * the first delay frames, and the replay test's */
static void fill_local(int upto)
{
    if (!mt.playing) {
        return;
    }
    const int me = ss.side;
    while (mt.last[me] < upto) {
        const int f = mt.last[me] + 1;
        WireInput in = wire_neutral();
        if (ss.replay) {
            in = replaytest_input(mt.port_of_side[me], f);
        } else if (f >= ss.delay) {
            /* Live play records the controller in pad_read */
            break;
        }
        put(mt.in[me], f, &in);
        mt.last[me] = f;
    }
}

static void hold(tgg_advance* adv, int frame)
{
    adv->hold = 1;
    mt.holds++;
    if (session_silence_ms() > SILENCE_MS) {
        char why[120];
        snprintf(why, sizeof why, "Nothing from another player for 10 seconds (frame %d).", frame);
        session_fail(why);
        adv->hold = 0;
    }
}

/* The newest frame every other active side's input is known up to */
static int others_known(void)
{
    int known = INT_MAX;
    for (int s = 0; s < ss.players; s++) {
        if (side_active(s) && s != ss.side && mt.last[s] < known) {
            known = mt.last[s];
        }
    }
    return known;
}

/* Whether every active link has this match's inputs from this game, or is in
 * the sudden death after it already */
static int next_ready(void)
{
    for (int l = 0; l < net_peers(); l++) {
        if (!ss.link[l].greeted || mt.next_seen[l] || !link_carries_active(l)) {
            continue;
        }
        for (int s = 0; s < ss.players; s++) {
            if (link_needs(l, s) && mt.acked[l][s] < mt.last[s]) {
                return 0;
            }
        }
    }
    return 1;
}

/* The sudden death, as the next match: the same players, its number after
 * this one's */
static void begin_next(void)
{
    const int active_count = mt.active_count;
    const int playing = mt.playing;
    int port_of_side[SIDES];
    memcpy(port_of_side, mt.port_of_side, sizeof port_of_side);
    const int controller = mt.controller;
    const uint32_t hash = mt.next_hash;
    reset(mt.number + 1, mt.seed);
    mt.active_count = active_count;
    mt.playing = playing;
    memcpy(mt.port_of_side, port_of_side, sizeof port_of_side);
    mt.controller = controller;
    mt.pending = 0;
    mt.live = 1;
    mt.hash = hash;
    mt.started_ms = net_now_ms();
    if (mt.playing) {
        tgg_log("match %u: sudden death, %d active / %d games, side %d plays port %d", mt.number,
                mt.active_count, ss.players, ss.side, mt.port_of_side[ss.side] + 1);
    } else {
        tgg_log("match %u: sudden death, %d active / %d games, side %d spectates", mt.number,
                mt.active_count, ss.players, ss.side);
    }
}

static void on_advance(tgg_advance* adv)
{
    if (ss.state == NETPLAY_OFF || ss.state == NETPLAY_FAILED) {
        return;
    }
    mt.ended_now = 0;
    if (ss.env && !ss.locked) {
        /* Before the boot's match: hold until the session is on (the frame
         * event says it) */
        if (adv->frame < 0) {
            adv->hold = 1;
        }
        return;
    }
    if (ss.env && ss.state == NETPLAY_CONNECTED && mt.pending) {
        boot_ports();
        ss.state = NETPLAY_PLAYING;
        tgg_log("match 1: %d active / %d games, side %d plays port %d", mt.active_count, ss.players,
                ss.side, mt.port_of_side[ss.side] + 1);
    }
    if (ss.state != NETPLAY_PLAYING) {
        return;
    }
    session_receive();
    if (ss.state != NETPLAY_PLAYING || mt.abandoned) {
        return;
    }
    if (mt.next) {
        if (!next_ready()) {
            /* The tied match's last inputs go on until every game has them:
             * a game that lacks one can't leave that match */
            session_send_lobby(0);
            send_all_inputs();
            if (adv->frame >= 0) {
                hold(adv, adv->frame);
            }
            return;
        }
        begin_next();
    }
    if (adv->frame < 0 || !mt.live) {
        /* Loading the match: keep in touch, and say what a joiner may still
         * need to start it */
        session_send_lobby(0);
        return;
    }
    const int frame = adv->frame;
    for (int l = 0; l < net_peers(); l++) {
        if (ss.link[l].greeted && !mt.link_in[l] && (!mt.playing || link_carries_active(l))) {
            /* The first frame waits for every required link to reach the match
             * (active players never wait on spectators) */
            if (!mt.waiting_start) {
                mt.waiting_start = 1;
                mt.wait_start_ms = net_now_ms();
            }
            session_send_lobby(0);
            send_all_inputs();
            hold(adv, frame);
            return;
        }
    }
    mt.waiting_start = 0;
    if (!mt.over) {
        fill_local(frame + ss.delay);
    }

    /* A wrong guess: run again from the oldest frame it was used on */
    const int confirmed_before = mt.confirmed;
    if (mt.rollback_to != INT_MAX) {
        const int to = mt.rollback_to;
        mt.rollback_to = INT_MAX;
        if (to < frame) {
            const int r = tgg_rollback(to);
            if (r == 0) {
                const unsigned depth = (unsigned) (frame - to);
                const double now = net_now_ms();
                mt.rollbacks++;
                mt.rolled_frames += depth;
                if (depth > mt.max_depth) {
                    mt.max_depth = depth;
                }
                if (mt.last_rb_ms == 0 || now - mt.last_rb_ms > 2000.0) {
                    mt.recent_rb_max = depth;
                } else if (depth > mt.recent_rb_max) {
                    mt.recent_rb_max = depth;
                }
                mt.last_rb_ms = now;
            } else {
                tgg_log("frame %d: can't roll back to frame %d (%d)", frame, to, r);
            }
        }
    }
    /* Confirmed: every input known and run on */
    const int known = others_known();
    const int confirmed = known < frame - 1 ? known : frame - 1;
    if (confirmed > mt.confirmed) {
        mt.confirmed = confirmed;
        tgg_rollback_confirm(confirmed);
    }
    mt.sum_ready = confirmed_before;
    compare_sums(confirmed_before);

    /* Hold when this frame would guess further ahead than a rollback reaches
     * (or for spectators, whenever the frame's real inputs haven't arrived yet),
     * or when an active player is ahead of an active peer it talks to. */
    const int input_wait = mt.playing
                               ? (known != INT_MAX && frame - known > ss.max_rollback)
                               : (known == INT_MAX || frame > known);
    int wait = input_wait;
    if (!wait && mt.playing) {
        const double frame_ms = 1000.0 / 60.0;
        double slowest = 1e18;
        for (int l = 0; l < net_peers(); l++) {
            if (!ss.link[l].greeted || mt.link_frame[l] <= 0) {
                continue;
            }
            /* Active players never pace against spectators; a joiner's link 0
             * carries either the playing host's frame or the spectating host's
             * relayed active-peer frame. */
            if (!link_carries_active(l)) {
                continue;
            }
            const double now = mt.link_frame[l] +
                               ((net_now_ms() - mt.link_frame_ms[l]) + ss.link[l].rtt_ms / 2) /
                                   frame_ms;
            if (now < slowest) {
                slowest = now;
            }
        }
        if (slowest < 1e17 && frame - slowest > 1.0 && frame - mt.last_sync_hold >= 10) {
            mt.last_sync_hold = frame;
            wait = 1;
        }
    }
    if (input_wait) {
        if (mt.hold_since_ms == 0) {
            mt.hold_since_ms = net_now_ms();
        }
    } else {
        mt.hold_since_ms = 0;
    }
    if (wait) {
        hold(adv, frame);
    }
    send_all_inputs();
}
TGG_ON(advance, on_advance);

/* The match's setup: its seed, and a hash of the setup to check the other
 * games have the same one */
static void on_setup(const tgg_match* data)
{
    if (mt.live && mt.over && mt.ended_now && !mt.abandoned && ss.state == NETPLAY_CONNECTED) {
        /* A match set up with no frame since the last one ended: a tie's
         * sudden death, which every game enters from the same frame. The
         * games play it as the next match. */
        mt.next = 1;
        mt.seed = mt.seed * 1664525u + 1013904223u;
        session_match_continues(mt.number + 1);
    } else if (!mt.pending || (ss.state != NETPLAY_PLAYING && !ss.env)) {
        return;
    } else {
        mt.pending = 0;
        mt.live = 1;
        mt.seed = ss.env ? ss.seed : mt.seed;
    }
    /* match_seed gives the same seed: the port starts the first frame from it
     * too, whatever the setup drew from this game's save */
    *HSD_RandSeedPtr = mt.seed;
    uint32_t h = 0x811c9dc5u;
    /* The rules (console offsets 0x00-0x37: kind, timer, stocks, items,
     * damage ratio, speed; from 0x38 they are this game's callbacks), the
     * players (from 0x60) and the stage are what matter */
    for (size_t i = 0; i < 0x38; i++) {
        h = (h ^ data->console[i]) * 0x01000193u;
    }
    for (size_t i = 0x60; i < TGG_CONSOLE_MATCH_SIZE; i++) {
        h = (h ^ data->console[i]) * 0x01000193u;
    }
    h = (h ^ (uint32_t) tgg_match_stage_number(data)) * 0x01000193u;
    h = h != 0 ? h : 1;
    if (mt.next) {
        mt.next_hash = h; /* the tied match's packets still carry its own */
    } else {
        mt.hash = h;
    }
}
TGG_ON(match_setup, on_setup);

/* The port of the controller this person holds: the setting's, else the one
 * in use, else the first one plugged in */
static int pick_controller(const PADStatus* raw)
{
    if (setting_controller >= 1 && setting_controller <= 4) {
        return setting_controller - 1;
    }
    if (mt.controller >= 0 && raw[mt.controller].err == PAD_ERR_NONE) {
        return mt.controller;
    }
    for (int port = 0; port < 4; port++) {
        if (raw[port].err == PAD_ERR_NONE) {
            return port;
        }
    }
    return -1;
}

/* Each run of each frame: every side's input */
static void on_pads(tgg_pads* pads)
{
    const int frame = tgg_frame();
    if (!mt.live || frame < 0 || ss.state != NETPLAY_PLAYING) {
        return;
    }
    const int me = ss.side;
    if (mt.playing && !ss.replay && !tgg_resim() && !mt.over) {
        /* This person's controller, read now, plays delay frames later */
        const int port = pick_controller(pads->raw);
        if (port != mt.controller && port >= 0) {
            tgg_log("frame %d: playing with the controller in port %d", frame, port + 1);
        }
        mt.controller = port;
        WireInput in = wire_neutral();
        if (port >= 0) {
            in = wire_from_pad(&pads->status[port], &pads->raw[port]);
        }
        fill_local(frame + ss.delay - 1);
        if (!have(mt.in[me], frame + ss.delay)) {
            put(mt.in[me], frame + ss.delay, &in);
            mt.last[me] = frame + ss.delay;
        }
    }
    int played[4] = { 0 };
    for (int s = 0; s < ss.players; s++) {
        if (!side_active(s)) {
            continue;
        }
        WireInput in;
        if (have(mt.in[s], frame)) {
            in = at(mt.in[s], frame)->in;
        } else if (s != me && mt.last[s] >= 0) {
            in = at(mt.in[s], mt.last[s])->in;
        } else {
            in = wire_neutral();
        }
        if (mt.playing && s != me) {
            put(mt.used[s], frame, &in);
        }
        const int port = mt.port_of_side[s];
        wire_to_pad(&in, &pads->status[port], &pads->raw[port]);
        played[port] = 1;
    }
    /* The ports nobody plays are empty on every machine */
    for (int port = 0; port < 4; port++) {
        if (!played[port]) {
            memset(&pads->raw[port], 0, sizeof pads->raw[port]);
            pads->raw[port].err = PAD_ERR_NO_CONTROLLER;
            tgg_pad_process(&pads->status[port], &pads->raw[port]);
        }
    }
    if (ss.replay) {
        replaytest_seed(frame);
    }
}
TGG_ON(pad_read, on_pads);

/* What the match did, for the log: how it ended (`ended`), or where it was
 * when the game left it */
static void report(int ended)
{
    if (mt.reported) {
        return;
    }
    mt.reported = 1;
    const int end = tgg_frame();
    char result[200] = "";
    size_t used = 0;
    int shown = 0;
    for (int s = 0; s < ss.players; s++) {
        if (!side_active(s)) {
            continue;
        }
        const int port = mt.port_of_side[s];
        const int w = snprintf(result + used, sizeof result - used, "%sP%d %d stocks left",
                               shown++ != 0 ? ", " : "", port + 1, Player_GetStocks(port));
        used = w > 0 && used + (size_t) w < sizeof result ? used + (size_t) w : used;
    }
    uint64_t sum = 0;
    const int last = end - 1;
    const int have_sum = tgg_frame_checksum(last, &sum) == 0;
    double rtt = 0;
    for (int l = 0; l < NET_PEERS; l++) {
        rtt = ss.link[l].rtt_ms > rtt ? ss.link[l].rtt_ms : rtt;
    }
    tgg_log("match %u %s at frame %d: %s; frame %d's checksum %016llx%s", mt.number,
            ended ? "over" : "left", end, result, last, (unsigned long long) sum,
            have_sum ? "" : " (not kept)");
    tgg_log("match %u: %u rollbacks (%u frames, deepest %u), %u holds, rtt %.0f ms", mt.number,
            mt.rollbacks, mt.rolled_frames, mt.max_depth, mt.holds, rtt);
    if (mt.desync_frame >= 0) {
        tgg_log("match %u: checksums: %u compared, %u differ, the first at frame %d", mt.number,
                mt.sums_compared, mt.desyncs, mt.desync_frame);
    } else {
        tgg_log("match %u: checksums: %u compared, all the same", mt.number, mt.sums_compared);
    }
}

static void on_match_end(void)
{
    if (!mt.live || mt.over) {
        return;
    }
    mt.over = 1;
    mt.ended_now = 1;
    report(1);
    session_match_over();
}
TGG_ON(match_end, on_match_end);

/* Whether a link still lacks inputs this game sends it (`active_only` skips
 * spectator links so quitting never hangs on a disconnected spectator) */
static int links_lack(int active_only)
{
    for (int l = 0; l < net_peers(); l++) {
        if (!ss.link[l].greeted || (active_only && !link_carries_active(l))) {
            continue;
        }
        for (int s = 0; s < ss.players; s++) {
            if (link_needs(l, s) && mt.acked[l][s] < mt.last[s]) {
                return 1;
            }
        }
    }
    return 0;
}

void match_linger(void)
{
    if (mt.number != 0 && (mt.over || mt.abandoned) && ss.state != NETPLAY_FAILED &&
        links_lack(0))
    {
        static double last;
        if (net_now_ms() - last >= 30) {
            last = net_now_ms();
            send_all_inputs();
        }
    }
}

void match_linger_until_done(void)
{
    if (mt.live && !mt.over) {
        report(0);
    }
    const double until = net_now_ms() + 3000;
    while (net_now_ms() < until && ss.state != NETPLAY_FAILED && mt.number != 0 && links_lack(1)) {
        session_receive();
        send_all_inputs();
        session_send_lobby(1);
        net_wait_ms(5);
    }
}

void match_abandon(void)
{
    if (!mt.live || mt.over || mt.abandoned) {
        return;
    }
    mt.abandoned = 1;
    report(0);
    tgg_match_finish();
}

/* Centered rounded status banner below the match timer */
static void draw_hud_banner(const tgg_rect* b, tgg_color dot, tgg_color border, const char* text)
{
    const float font = 15.0f;
    const float pad_x = 12.0f;
    const float dot_r = 3.5f;
    const float dot_gap = 8.0f;
    const float tw = tgg_draw_text_width(font, text);
    const float w = pad_x * 2.0f + dot_r * 2.0f + dot_gap + tw;
    const float h = 28.0f;
    const float x = b->x + (b->w - w) * 0.5f;
    const float y = b->y + 84.0f;
    tgg_ui_rounded_rect(x, y, w, h, 7.0f, TGG_UI_BG_PANEL_DEEP, border, 1.25f);
    tgg_draw_circle(x + pad_x + dot_r, y + h * 0.5f, dot_r, dot);
    tgg_draw_text(x + pad_x + dot_r * 2.0f + dot_gap, y + (h - font) * 0.5f - 0.5f, font,
                  TGG_UI_TEXT_PRIMARY, TGG_ALIGN_LEFT, text);
}

/* Subtle top-right Slippi-style ping / delay / rollback pill */
static void draw_hud_telemetry(const tgg_rect* b, double now)
{
    if (setting_hud <= 0) {
        return;
    }
    double rtt = 0;
    for (int l = 0; l < NET_PEERS; l++) {
        if (ss.link[l].greeted && ss.link[l].rtt_ms > rtt) {
            rtt = ss.link[l].rtt_ms;
        }
    }
    const int recent_rb = (mt.last_rb_ms > 0 && now - mt.last_rb_ms < 2000.0 && mt.recent_rb_max > 0)
                              ? (int) mt.recent_rb_max
                              : 0;
    char ping_txt[24];
    if (rtt > 0) {
        snprintf(ping_txt, sizeof ping_txt, "%d ms", (int) (rtt + 0.5));
    } else {
        snprintf(ping_txt, sizeof ping_txt, "-- ms");
    }
    char extra_txt[48] = "";
    tgg_color extra_col = TGG_UI_TEXT_MUTED;
    if (setting_hud >= 2) {
        if (mt.rollbacks > 0) {
            snprintf(extra_txt, sizeof extra_txt, "D%d  RB %df (%u)", ss.delay, recent_rb,
                     mt.rollbacks);
        } else {
            snprintf(extra_txt, sizeof extra_txt, "D%d  RB 0f", ss.delay);
        }
        if (recent_rb >= 4) {
            extra_col = TGG_UI_TEXT_BAD;
        } else if (recent_rb > 0) {
            extra_col = TGG_UI_TEXT_GOLD;
        }
    } else if (recent_rb > 0) {
        snprintf(extra_txt, sizeof extra_txt, "RB %df", recent_rb);
        extra_col = recent_rb >= 4 ? TGG_UI_TEXT_BAD : TGG_UI_TEXT_GOLD;
    }

    const float font = 13.0f;
    const float pad_x = 8.0f;
    const float dot_r = 3.0f;
    const float dot_gap = 6.0f;
    const float seg_gap = 8.0f;
    const float ping_w = tgg_draw_text_width(font, ping_txt);
    const float extra_w = extra_txt[0] != '\0' ? tgg_draw_text_width(font, extra_txt) : 0.0f;
    const float w = pad_x * 2.0f + dot_r * 2.0f + dot_gap + ping_w +
                    (extra_w > 0.0f ? seg_gap + extra_w : 0.0f);
    const float h = 22.0f;
    const float x = b->x + b->w - w - 10.0f;
    const float y = b->y + 8.0f;
    const tgg_color dot_col = tgg_ui_ping_color((float) rtt);
    const tgg_color pill_bg = TGG_RGBA(9, 13, 32, 168);
    const tgg_color pill_border = TGG_RGBA(106, 134, 226, 84);

    tgg_ui_rounded_rect(x, y, w, h, 6.0f, pill_bg, pill_border, 1.0f);
    tgg_draw_circle(x + pad_x + dot_r, y + h * 0.5f, dot_r, dot_col);
    float tx = x + pad_x + dot_r * 2.0f + dot_gap;
    const float ty = y + (h - font) * 0.5f - 0.5f;
    tgg_draw_text(tx, ty, font, TGG_UI_TEXT_PRIMARY, TGG_ALIGN_LEFT, ping_txt);
    if (extra_w > 0.0f) {
        tx += ping_w + seg_gap;
        tgg_draw_text(tx, ty, font, extra_col, TGG_ALIGN_LEFT, extra_txt);
    }
}

/* Player handle pill centered cleanly under each active player's HUD card */
static void draw_hud_names(const tgg_rect* b)
{
    static const tgg_color port_col[4] = {
        TGG_RGBA(246, 86, 86, 255),
        TGG_RGBA(86, 156, 255, 255),
        TGG_RGBA(250, 212, 72, 255),
        TGG_RGBA(88, 224, 128, 255),
    };
    const float font = 12.5f;
    const float pad_x = 7.0f;
    const float dot_r = 2.6f;
    const float dot_gap = 5.0f;
    const float h = 19.0f;
    const float max_text_w = 108.0f;
    const tgg_color pill_bg = TGG_RGBA(9, 13, 32, 178);
    const tgg_color pill_border = TGG_RGBA(106, 134, 226, 84);

    for (int s = 0; s < ss.players; s++) {
        if (!side_active(s)) {
            continue;
        }
        const int port = mt.port_of_side[s];
        if (port < 0 || port >= 4) {
            continue;
        }
        const char* who = tgg_session_name(s);
        if (who == NULL || who[0] == '\0') {
            continue;
        }
        const float hx = tgg_player_hud_x((tgg_player) port);
        const float hy = tgg_player_hud_y((tgg_player) port);
        if (hx < 0.0f || hy < 0.0f) {
            continue;
        }
        char fit[48];
        tgg_draw_text_fit(fit, sizeof fit, font, max_text_w, who);
        const float tw = tgg_draw_text_width(font, fit);
        const float w = pad_x * 2.0f + dot_r * 2.0f + dot_gap + tw;
        float x = hx - w * 0.5f;
        if (x < b->x + 4.0f) {
            x = b->x + 4.0f;
        } else if (x + w > b->x + b->w - 4.0f) {
            x = b->x + b->w - w - 4.0f;
        }
        float y = hy + 3.0f;
        if (y + h > b->y + b->h - 3.0f) {
            y = b->y + b->h - h - 3.0f;
        }
        tgg_ui_rounded_rect(x, y, w, h, 5.0f, pill_bg, pill_border, 1.0f);
        tgg_draw_circle(x + pad_x + dot_r, y + h * 0.5f, dot_r, port_col[port]);
        tgg_draw_text(x + pad_x + dot_r * 2.0f + dot_gap, y + (h - font) * 0.5f - 0.5f, font,
                      TGG_UI_TEXT_PRIMARY, TGG_ALIGN_LEFT, fit);
    }
}

/* In-match netplay HUD: subtle ping/rollback readout, player names under HUD,
 * plus clear banners when syncing start, stalling/reconnecting, or desynced */
static void on_hud(void)
{
    if (!mt.live) {
        return;
    }
    const tgg_rect b = tgg_draw_bounds();
    const double now = net_now_ms();
    if (!mt.over && ss.state == NETPLAY_PLAYING) {
        draw_hud_telemetry(&b, now);
        draw_hud_names(&b);
    }
    if (mt.desync_frame >= 0) {
        char text[96];
        snprintf(text, sizeof text, "Games stopped matching (frame %d). This match won't count.",
                 mt.desync_frame);
        draw_hud_banner(&b, TGG_UI_TEXT_GOLD, TGG_UI_TEXT_GOLD, text);
        return;
    }
    if (mt.over || mt.abandoned || ss.state != NETPLAY_PLAYING) {
        return;
    }
    static const char* const dots[4] = { "", ".", "..", "..." };
    const char* el = dots[((unsigned) (now / 350.0)) & 3u];
    const double silence = session_silence_ms();
    if (silence >= 1000.0) {
        int secs = (int) ((SILENCE_MS - silence + 999.0) / 1000.0);
        if (secs < 1) {
            secs = 1;
        }
        char text[64];
        snprintf(text, sizeof text, "Waiting for opponent%s (%ds)", el, secs);
        const tgg_color col = secs <= 3 ? TGG_UI_TEXT_BAD : TGG_UI_TEXT_GOLD;
        draw_hud_banner(&b, col, col, text);
    } else if (mt.waiting_start && now - mt.wait_start_ms >= 250.0) {
        char text[48];
        snprintf(text, sizeof text, "Syncing match start%s", el);
        draw_hud_banner(&b, TGG_UI_BG_FILL, TGG_UI_BORDER_BRIGHT, text);
    } else if (mt.hold_since_ms > 0 && now - mt.hold_since_ms >= 350.0) {
        char text[48];
        snprintf(text, sizeof text, "%s%s", mt.playing ? "Waiting for opponent" : "Waiting for match",
                 el);
        draw_hud_banner(&b, TGG_UI_TEXT_GOLD, TGG_UI_BORDER_BRIGHT, text);
    }
}
TGG_ON(hud_draw, on_hud);
