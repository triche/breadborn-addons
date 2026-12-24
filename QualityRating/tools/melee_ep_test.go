//go:build with_db

// Measures Retribution Paladin and Enhancement Shaman with the WoWSims Forever simulator. Not part of the addon.
// Run it with simulate.sh, which puts it in a folder of its own inside the simulator.
//
// Most of these specs' weights in ../Weights.lua are the ones WoWSims publishes, which simulate.sh prints too. This
// checks them, and is the source of what WoWSims doesn't publish: MeleeCrit and SpellCrit, Retribution's pastCap for
// Hit, and the damage stats of Retribution's leveling weights.
//
// Prints each stat's worth in Attack Power. Hit, expertise, crit and haste are already converted to per 1%.
package meleeep

import (
	"fmt"
	"testing"

	"github.com/wowsims/forever/sim/common"
	"github.com/wowsims/forever/sim/core"
	"github.com/wowsims/forever/sim/core/proto"
	"github.com/wowsims/forever/sim/core/simsignals"
	"github.com/wowsims/forever/sim/core/stats"
	"github.com/wowsims/forever/sim/paladin/retribution"
	"github.com/wowsims/forever/sim/shaman/enhancement"
	"github.com/wowsims/forever/sim/siml"
)

const (
	hitCap       = 8
	expertiseCap = 6.5
)

func init() {
	retribution.RegisterRetributionPaladin()
	enhancement.RegisterEnhancementShaman()
	common.RegisterAllEffects()
}

func readSiml(t *testing.T, path string) *siml.File {
	file, err := siml.ReadFile("../../ui/specs/" + path)
	if err != nil {
		t.Fatal(err)
	}
	return file
}

func TestRetributionEp(t *testing.T) {
	measureEp(t, "Retribution, Unsealed Wrath build", readSiml(t, "paladin/retribution/defaults.siml"),
		core.GetAplRotation("../../ui/specs/paladin/retribution/apls", "default").Rotation,
		&proto.Player_RetributionPaladin{RetributionPaladin: &proto.RetributionPaladin{
			Options: &proto.RetributionPaladin_Options{ClassOptions: &proto.PaladinOptions{}},
		}})
}

func TestEnhancementEp(t *testing.T) {
	defaults := readSiml(t, "shaman/enhancement/defaults.siml")
	measureEp(t, "Enhancement", defaults, defaults.Rotation(),
		&proto.Player_EnhancementShaman{EnhancementShaman: &proto.EnhancementShaman{
			Options: &proto.EnhancementShaman_Options{ClassOptions: &proto.ShamanOptions{ImbueMh: proto.ShamanImbue_WindfuryWeapon}},
		}})
}

func measureEp(t *testing.T, spec string, defaults *siml.File, rotation *proto.APLRotation, options any) {
	const iterations = 20000
	weigh := []proto.Stat{
		proto.Stat_StatAttackPower, proto.Stat_StatStrength, proto.Stat_StatAgility, proto.Stat_StatIntellect,
		proto.Stat_StatSpirit, proto.Stat_StatMP5, proto.Stat_StatSpellDamage, proto.Stat_StatHolyDamage,
		proto.Stat_StatFireDamage, proto.Stat_StatNatureDamage, proto.Stat_StatSpellPiercing, proto.Stat_StatArmorPenetration,
		proto.Stat_StatHitRating, proto.Stat_StatExpertiseRating, proto.Stat_StatCritRating, proto.Stat_StatHasteRating,
	}
	perPercent := map[proto.Stat]float64{
		proto.Stat_StatHitRating:       core.HitRatingPerHitPercent,
		proto.Stat_StatExpertiseRating: core.ExpertiseRatingPerExpertisePercent,
		proto.Stat_StatCritRating:      core.CritRatingPerCritPercent,
	}
	weighPseudo := []struct {
		name string
		stat proto.PseudoStat
	}{
		{"MeleeCrit", proto.PseudoStat_PseudoStatMeleeCritPercent},
		{"SpellCrit", proto.PseudoStat_PseudoStatSpellCritPercent},
		{"WeaponDps", proto.PseudoStat_PseudoStatMainHandDps},
	}

	for _, run := range []struct {
		name     string
		duration float64
		buffed   bool
	}{
		{"level 60", 180, true},
		{"leveling: no buffs or consumables, short fight", 60, false},
	} {
		request := func(iterations int32, bonusHit, bonusExpertise, bonusHaste float64) *proto.RaidSimRequest {
			settings, preset := defaults.Settings, defaults.Settings.GetPlayer()
			bonus := make([]float64, stats.ProtoStatsLen)
			bonus[proto.Stat_StatHitRating] = bonusHit * core.HitRatingPerHitPercent
			bonus[proto.Stat_StatExpertiseRating] = bonusExpertise * core.ExpertiseRatingPerExpertisePercent
			bonus[proto.Stat_StatHasteRating] = bonusHaste * core.HasteRatingPerHastePercent
			player := core.WithSpec(&proto.Player{
				Class: preset.GetClass(), Race: preset.GetRace(), TalentsString: preset.GetTalentsString(), Rotation: rotation,
				Equipment: defaults.Equipment(), Consumables: preset.GetConsumables(), Buffs: preset.GetBuffs(),
				Profession1: preset.GetProfession1(), Profession2: preset.GetProfession2(),
				BonusStats:         &proto.UnitStats{Stats: bonus},
				DistanceFromTarget: 5, ReactionTimeMs: 150, ReactionTimeMaxMs: 350,
			}, options)
			partyBuffs, raidBuffs, debuffs := settings.GetPartyBuffs(), settings.GetRaidBuffs(), settings.GetDebuffs()
			if !run.buffed {
				player.Consumables, player.Buffs = &proto.ConsumesSpec{}, &proto.IndividualBuffs{}
				partyBuffs, raidBuffs, debuffs = &proto.PartyBuffs{}, &proto.RaidBuffs{}, &proto.Debuffs{}
			}
			encounter := core.MakeSingleTargetEncounter(10)
			encounter.Duration = run.duration
			return &proto.RaidSimRequest{
				Raid: core.SinglePlayerRaidProto(player, partyBuffs, raidBuffs, debuffs), Encounter: encounter,
				SimOptions: &proto.SimOptions{RandomSeed: 101, Iterations: iterations},
			}
		}

		sim := core.NewSim(request(1, 0, 0, 0), simsignals.CreateSignals())
		sim.Reset()
		character := sim.Raid.Parties[0].Players[0].GetCharacter()
		hit, expertise := character.GetStat(stats.PhysicalHitPercent), character.GetStat(stats.ExpertisePercent)

		measure := func(atHit, atExpertise float64) *proto.StatWeightValues {
			base := request(iterations, atHit-hit, atExpertise-expertise, 0)
			pseudoStats := make([]proto.PseudoStat, len(weighPseudo))
			for i, pseudo := range weighPseudo {
				pseudoStats[i] = pseudo.stat
			}
			result := core.StatWeights(&proto.StatWeightsRequest{
				Player: base.Raid.Parties[0].Players[0], RaidBuffs: base.Raid.Buffs, PartyBuffs: base.Raid.Parties[0].Buffs,
				Debuffs: base.Raid.Debuffs, Encounter: base.Encounter, SimOptions: base.SimOptions,
				StatsToWeigh: weigh, PseudoStatsToWeigh: pseudoStats, EpReferenceStat: proto.Stat_StatAttackPower,
			})
			if result.Error != nil {
				t.Fatal(result.Error.Message)
			}
			return result.Dps
		}
		below := measure(hitCap-2, expertiseCap-1.5)
		past := measure(hitCap+0.5, expertiseCap+0.5)

		// A small step can cross a point where one more cast fits, so take the average over 8%.
		dps := func(haste float64) float64 {
			return core.RunRaidSim(request(iterations, hitCap-2-hit, expertiseCap-1.5-expertise, haste)).RaidMetrics.Dps.Avg
		}
		haste := (dps(8) - dps(0)) / 8 / below.Weights.Stats[proto.Stat_StatAttackPower]

		fmt.Printf("\n%s - %s (%.1f%% hit, %.1f%% expertise before adjusting)\n", spec, run.name, hit, expertise)
		fmt.Printf("  %-16s %10s %10s\n", "", "below caps", "past caps")
		for _, stat := range weigh {
			if stat == proto.Stat_StatHasteRating {
				fmt.Printf("  %-16s %10.2f\n", stats.Stat(stat).StatName(), haste)
				continue
			}
			scale := 1.0
			if s, ok := perPercent[stat]; ok {
				scale = s
			}
			fmt.Printf("  %-16s %10.2f %10.2f\n", stats.Stat(stat).StatName(), below.EpValues.Stats[stat]*scale, past.EpValues.Stats[stat]*scale)
		}
		for _, pseudo := range weighPseudo {
			fmt.Printf("  %-16s %10.2f %10.2f\n", pseudo.name, below.EpValues.PseudoStats[pseudo.stat], past.EpValues.PseudoStats[pseudo.stat])
		}
	}
}
