//go:build with_db

// Measures the Restoration Shaman weights in ../Weights.lua with the WoWSims Forever simulator, so they can be redone
// after a patch. Not part of the addon. Run it with simulate.sh.
//
// Prints each stat's worth in Healing for several fight lengths. Crit and haste are already converted to per 1%.
// The simulator heals nonstop and counts overhealing, so how much mana it needs depends mostly on the fight length.
package restoration

import (
	"fmt"
	"testing"

	"github.com/wowsims/forever/sim/core"
	"github.com/wowsims/forever/sim/core/proto"
	"github.com/wowsims/forever/sim/core/stats"
)

// Icy Veins' pre-raid best in slot list, in the simulator's slot order. The simulator has no set of its own.
var epGear = []*proto.ItemSpec{
	{Id: 252561, Enchant: 2544}, // Living Crown
	{Id: 18723, Enchant: 8219},  // Animated Chain Necklace
	{Id: 274222},                // Premier Linkmail Pauldrons
	{Id: 18510},                 // Hide of the Wild
	{Id: 13346, Enchant: 1893},  // Robes of the Exalted
	{Id: 13969, Enchant: 2566},  // Loomguard Armbraces
	{Id: 12554, Enchant: 8492},  // Hands of the Exalted Herald
	{Id: 14553},                 // Sash of Mercy
	{Id: 18386, Enchant: 2544},  // Padre's Trousers
	{Id: 274217},                // Premier Linkmail Walkers
	{Id: 16058},                 // Fordring's Seal
	{Id: 22334},                 // Band of Mending
	{Id: 272439},                // Serenity Field
	{Id: 11819},                 // Second Wind
	{Id: 13360, Enchant: 8216},  // Gift of the Elven Magi
	{Id: 19312, Enchant: 7661},  // Lei of the Lifegiver
	{Id: 249398},                // Polished Driftwood Icon
}

// The simulator's rotation never puts Water Shield up, which would leave out the mana that crits return.
func withWaterShield(rotation *proto.APLRotation) *proto.APLRotation {
	waterShield := &proto.ActionID{RawId: &proto.ActionID_SpellId{SpellId: 408510}}
	rotation.PriorityList = append([]*proto.APLListItem{{Action: &proto.APLAction{
		Condition: &proto.APLValue{Value: &proto.APLValue_AuraIsInactive{AuraIsInactive: &proto.APLValueAuraIsInactive{AuraId: waterShield}}},
		Action:    &proto.APLAction_CastSpell{CastSpell: &proto.APLActionCastSpell{SpellId: waterShield}},
	}}}, rotation.PriorityList...)
	return rotation
}

func TestRestorationEp(t *testing.T) {
	const iterations = 20000
	weigh := []proto.Stat{
		proto.Stat_StatHealingPower, proto.Stat_StatIntellect, proto.Stat_StatSpirit, proto.Stat_StatMP5,
		proto.Stat_StatCritRating, proto.Stat_StatHasteRating,
	}

	for _, duration := range []float64{60, 120, 180, 240, 300} {
		request := func(iterations int32, bonusHaste float64) *proto.RaidSimRequest {
			// The simulator's own Restoration defaults (ui/specs/shaman/restoration/presets.ts).
			player := core.WithSpec(&proto.Player{
				Class: proto.Class_ClassShaman, Race: proto.Race_RaceTroll, TalentsString: "--5533523315513151",
				Equipment:   &proto.EquipmentSpec{Items: epGear},
				Rotation:    withWaterShield(core.GetAplRotation("../../../ui/specs/shaman/restoration/rotations", "chain_heal").Rotation),
				Profession1: proto.Profession_Leatherworking, Profession2: proto.Profession_Enchanting,
				Buffs: &proto.IndividualBuffs{GreaterBlessingOfKings: true, GreaterBlessingOfWisdom: 1},
				Consumables: &proto.ConsumesSpec{
					FlaskId: 13511, FoodId: 249870, MhImbueId: 20747, ResourcePotId: 13444, ConjuredId: 12662,
					ElixirIds: []int32{250333, 250337, 250341, 250329},
				},
				DistanceFromTarget: 20, ReactionTimeMs: 150, ReactionTimeMaxMs: 350,
			}, &proto.Player_RestorationShaman{RestorationShaman: &proto.RestorationShaman{
				Options: &proto.RestorationShaman_Options{ClassOptions: &proto.ShamanOptions{}},
			}})
			bonus := make([]float64, stats.ProtoStatsLen)
			bonus[proto.Stat_StatHasteRating] = bonusHaste * core.HasteRatingPerHastePercent
			player.BonusStats = &proto.UnitStats{Stats: bonus}
			raid := core.SinglePlayerRaidProto(player,
				&proto.PartyBuffs{ManaSpringTotem: 1},
				&proto.RaidBuffs{ArcaneIntellect: true, MarkOfTheWild: true, PowerWordFortitude: true, PrayerOfSpirit: true},
				&proto.Debuffs{})
			raid.TargetDummies = 4
			encounter := core.MakeSingleTargetEncounter(10)
			encounter.Duration = duration
			return &proto.RaidSimRequest{
				Raid: raid, Encounter: encounter,
				SimOptions: &proto.SimOptions{RandomSeed: 101, Iterations: iterations},
			}
		}

		check := core.RunRaidSim(request(2000, 0))
		if check.Error != nil {
			t.Fatal(check.Error.Message)
		}
		metrics := check.RaidMetrics.Parties[0].Players[0]

		base := request(iterations, 0)
		result := core.StatWeights(&proto.StatWeightsRequest{
			Raid: base.Raid, Player: base.Raid.Parties[0].Players[0], RaidBuffs: base.Raid.Buffs, PartyBuffs: base.Raid.Parties[0].Buffs,
			Debuffs: base.Raid.Debuffs, Encounter: base.Encounter, SimOptions: base.SimOptions,
			StatsToWeigh: weigh, EpReferenceStat: proto.Stat_StatSpellDamage, HpsReferenceStat: proto.Stat_StatHealingPower,
		})
		if result.Error != nil {
			t.Fatal(result.Error.Message)
		}

		fmt.Printf("\n%.0f second fight: %.0f healing per second, %.0f seconds out of mana\n", duration, metrics.Hps.Avg, metrics.SecondsOomAvg)
		for _, stat := range weigh {
			value := result.Hps.EpValues.Stats[stat]
			if stat == proto.Stat_StatCritRating {
				value *= core.CritRatingPerCritPercent
			}
			if stat == proto.Stat_StatHasteRating {
				// A small step can cross a point where one more cast fits, so take the average over 8%.
				hps := func(haste float64) float64 {
					return core.RunRaidSim(request(iterations, haste)).RaidMetrics.Parties[0].Players[0].Hps.Avg
				}
				value = (hps(8) - hps(0)) / 8 / result.Hps.Weights.Stats[proto.Stat_StatHealingPower]
			}
			fmt.Printf("  %-16s %6.2f\n", stats.Stat(stat).StatName(), value)
		}
	}
}
