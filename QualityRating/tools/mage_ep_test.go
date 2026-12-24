//go:build with_db

// Measures the Arcane and Frost Mage weights in ../Weights.lua with the WoWSims Forever simulator, so they can be redone
// after a patch. Not part of the addon. Run it with simulate.sh.
//
// Prints each stat's worth in Spell Damage. Hit, crit and haste are already converted to per 1%.
//
// Frostbolt and other spells with a slow also miss 1/6% less for each point of Spell Piercing (the simulator's
// docs/evidence/EV-0301). Weights.lua counts that part as hit, so it is taken out of the Spell Piercing printed for Frost.
package mage

import (
	"fmt"
	"testing"

	"github.com/wowsims/forever/sim/core"
	"github.com/wowsims/forever/sim/core/proto"
	"github.com/wowsims/forever/sim/core/simsignals"
	"github.com/wowsims/forever/sim/core/stats"
)

type epSpec struct {
	name             string
	config           core.CharacterSuiteConfig
	talents          string
	distance         float64
	weaponImbue      int32
	hit              float64 // Where hit is measured: well below the spec's cap, where it still has its full value.
	piercingHits     bool
	preRaid, raidSet string
}

func TestMageEp(t *testing.T) {
	// Talents, distance and imbue are the simulator's presets (ui/specs/mage/dps/presets.ts).
	specs := []epSpec{
		{"Arcane", arcaneSuite(), "050205223101311531-5500003-003", 20, 277502, 12, false, "preraid", "raidArcane"},
		{"Frost, Incinerate build", frostSuite(), "203205-3-053500031121331251", 28, 277501, 6, true, "preraidFrost", "raidFrost"},
		{"Frost, Arcane Meditation build", frostSuite(), "2032250100003--053500001121331251", 28, 277501, 6, true, "preraidFrost", "raidFrost"},
	}
	for _, spec := range specs {
		measureEp(t, spec, "level 60, pre-raid gear", spec.preRaid, 180, true)
		measureEp(t, spec, "level 60, raid gear", spec.raidSet, 180, true)
		measureEp(t, spec, "leveling: no raid buffs, short fight", spec.preRaid, 60, false)
	}
}

func measureEp(t *testing.T, spec epSpec, name, gear string, duration float64, buffed bool) {
	const iterations = 20000
	weigh := []proto.Stat{
		proto.Stat_StatSpellDamage, proto.Stat_StatArcaneDamage, proto.Stat_StatFireDamage, proto.Stat_StatFrostDamage,
		proto.Stat_StatIntellect, proto.Stat_StatSpirit, proto.Stat_StatMP5, proto.Stat_StatSpellPiercing,
		proto.Stat_StatHitRating, proto.Stat_StatCritRating, proto.Stat_StatHasteRating,
	}
	perPercent := map[proto.Stat]float64{
		proto.Stat_StatHitRating:  core.HitRatingPerHitPercent,
		proto.Stat_StatCritRating: core.CritRatingPerCritPercent,
	}

	request := func(iterations int32, bonusHit, bonusHaste float64) *proto.RaidSimRequest {
		config := spec.config
		raidBuffs, partyBuffs, debuffs := &proto.RaidBuffs{ArcaneIntellect: true}, &proto.PartyBuffs{}, &proto.Debuffs{}
		player := &proto.Player{
			Class: config.Class, Race: proto.Race_RaceTroll, TalentsString: spec.talents, Rotation: config.Rotation.Rotation,
			Equipment:   core.GetGearSet("../../ui/specs/mage/dps/gear_sets", gear).GearSet,
			Profession1: config.Profession1, Profession2: config.Profession2,
			Consumables: &proto.ConsumesSpec{}, Buffs: &proto.IndividualBuffs{},
			DistanceFromTarget: spec.distance, ReactionTimeMs: 150, ReactionTimeMaxMs: 350, ChannelClipDelayMs: 100, ChannelClipDelayMaxMs: 250,
		}
		if buffed {
			// The simulator's own Mage defaults, without Dark Inspiration.
			raidBuffs = &proto.RaidBuffs{PrayerOfSpirit: true, ArcaneIntellect: true, MarkOfTheWild: true, PowerWordFortitude: true, MoonkinAura: true}
			partyBuffs = &proto.PartyBuffs{ManaSpringTotem: 2, ManaTideTotems: 1}
			debuffs = &proto.Debuffs{CurseOfElements: true, JudgementOfWisdom: true}
			player.Buffs = &proto.IndividualBuffs{GreaterBlessingOfKings: true, GreaterBlessingOfWisdom: 1}
			player.Consumables = &proto.ConsumesSpec{
				FlaskId: config.Consumables.FlaskId, FoodId: config.Consumables.FoodId, ElixirIds: config.Consumables.ElixirIds,
				MhImbueId: config.Consumables.MhImbueId, MhWeaponImbueId: spec.weaponImbue,
				ResourcePotId: config.Consumables.ResourcePotId, ExtraIds: config.Consumables.ExtraIds,
			}
		}
		bonus := make([]float64, stats.ProtoStatsLen)
		bonus[proto.Stat_StatHitRating] = bonusHit * core.HitRatingPerHitPercent
		bonus[proto.Stat_StatHasteRating] = bonusHaste * core.HasteRatingPerHastePercent
		player.BonusStats = &proto.UnitStats{Stats: bonus}

		encounter := core.MakeSingleTargetEncounter(10)
		encounter.Duration = duration
		return &proto.RaidSimRequest{
			Raid:       core.SinglePlayerRaidProto(core.WithSpec(player, config.SpecOptions.SpecOptions), partyBuffs, raidBuffs, debuffs),
			Encounter:  encounter,
			SimOptions: &proto.SimOptions{RandomSeed: 101, Iterations: iterations},
		}
	}

	sim := core.NewSim(request(1, 0, 0), simsignals.CreateSignals())
	sim.Reset()
	hit := sim.Raid.Parties[0].Players[0].GetCharacter().GetStat(stats.SpellHitPercent)

	base := request(iterations, spec.hit-hit, 0)
	result := core.StatWeights(&proto.StatWeightsRequest{
		Player: base.Raid.Parties[0].Players[0], RaidBuffs: base.Raid.Buffs, PartyBuffs: base.Raid.Parties[0].Buffs,
		Debuffs: base.Raid.Debuffs, Encounter: base.Encounter, SimOptions: base.SimOptions,
		StatsToWeigh: weigh, EpReferenceStat: proto.Stat_StatSpellDamage,
	})
	if result.Error != nil {
		t.Fatal(result.Error.Message)
	}

	fmt.Printf("\n%s - %s (%.1f%% hit before adjusting)\n", spec.name, name, hit)
	for _, stat := range weigh {
		value := result.Dps.EpValues.Stats[stat]
		if scale, ok := perPercent[stat]; ok {
			value *= scale
		}
		switch {
		case stat == proto.Stat_StatHasteRating:
			// A small step can cross a point where one more cast fits, so take the average over 8%.
			dps := func(haste float64) float64 {
				return core.RunRaidSim(request(iterations, spec.hit-hit, haste)).RaidMetrics.Dps.Avg
			}
			value = (dps(8) - dps(0)) / 8 / result.Dps.Weights.Stats[proto.Stat_StatSpellDamage]
		case stat == proto.Stat_StatSpellPiercing && spec.piercingHits:
			value -= result.Dps.EpValues.Stats[proto.Stat_StatHitRating] * core.HitRatingPerHitPercent / 6
		}
		fmt.Printf("  %-16s %6.2f\n", stats.Stat(stat).StatName(), value)
	}
}
