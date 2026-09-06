class Sunniesnow::Convert::Tanbeat < Sunniesnow::Convert::Converter

	class TanbeatData

		class Note
			attr_reader :id, :type, :beat, :duration_beats, :x, :y, :link, :angle, :mark

			def initialize input
				@id = input[:_id]
				@type = input[:NoteType]
				@beat = input[:HitBeatPoint] / 1000.0
				@duration_beats = input[:Hold] / 1000.0
				@x = input[:PosX]
				@y = input[:PosY]
				@link = input[:LinkId]
				@angle = input[:Angle] * Math::PI / 180
				@mark = input[:Mark]
			end

			def time bps
				@beat / bps
			end

			def to_sunniesnow bps
				return @sunniesnow_note if @sunniesnow_note
				type = %i[tap tap drag hold dragFlick][@type]
				@sunniesnow_note = Sunniesnow::Chart::Event.new time(bps), type
				@sunniesnow_note[:x] = @x * 12.5
				@sunniesnow_note[:y] = @y * 12.5
				@sunniesnow_note[:duration] = @duration_beats / bps if type == :hold
				@sunniesnow_note[:angle] = [@angle, @angle + Math::PI] if type == :dragFlick
				@sunniesnow_note
			end
		end

		class GuideLine
			attr_reader :id, :notes, :x, :y, :trail_time

			def initialize input, notes
				@id = input[:_id]
				@notes = input[:NoteIdList].map &notes
				@notes.compact!
				@notes.sort_by! &:beat
				@x = input[:FirstOffstV2][:x]
				@y = input[:FirstOffstV2][:y]
				@trail_time = input[:LineTrailTime]
			end

			def to_sunniesnow bps
				return [] if @notes.empty?
				result = [Sunniesnow::Chart::Event.new(@notes.first.time(bps) - 1, :placeholder)]
				result.first[:tipPoint] = @id
				result.first[:x] = (@notes.first.x + @x) * 12.5
				result.first[:y] = (@notes.first.y + @y) * 12.5
				@notes.each do |note|
					event = note.to_sunniesnow bps
					if event[:tipPoint]
						new_event = Sunniesnow::Chart::Event.new note.time(bps), :placeholder
						new_event[:x] = event[:x]
						new_event[:y] = event[:y]
						result.push new_event
						event = new_event
					end
					event[:tipPoint] = @id
				end
				result
			end
		end

		class NoteGroup
			attr_reader :id, :notes, :type, :overlay, :time

			def initialize input, notes
				@id = input[:_id]
				@notes = input[:NoteIdList].map &notes
				@type = input[:NoteGroupType]
				@overlay = input[:Overlay]
				@time = input[:Time]
			end

			def to_guide_lines
				return [] if @type.zero? || @notes.any?(&:nil?)
				notes_hash = Hash[@notes.map { [_1.id, _1] }]
				[@notes, @notes.reverse].each_with_index.map do |(note1, note2), i|
					GuideLine.new({
						_id: @id * (-1)**i,
						NoteIdList: [note1.id],
						FirstOffstV2: {
							x: (note2.x - note1.x) * @overlay,
							y: (note2.y - note1.y) * @overlay,
						},
						LineTrailTime: 0.0,
					}, notes_hash)
				end
			end
		end

		attr_reader :name, :music_name, :nbpm, :bpm, :notes, :guide_lines

		def initialize input
			@name = input[:Name]
			@music_name = input[:MusicName]
			@nbpm = input[:NBPM]
			@bpm = input[:BPM]
			@notes = Hash[input[:TanbeatDataList].map { [_1[:_id], Note.new(_1)] }]
			note_groups = input.fetch(:TanbeatNoteGroupDataList, []).map { NoteGroup.new _1, @notes }
			@guide_lines = input.fetch(:TanbeatGuideLineDataList, []).map { GuideLine.new _1, @notes }
			@guide_lines.concat note_groups.flat_map &:to_guide_lines
		end

		def difficulty_name
			{ Easy: '简律', Normal: '应律', Hard: '神律' }[@name[/_(Easy|Normal|Hard)$/, 1]&.to_sym] || '未知'
		end

		def difficulty_color
			{ Easy: '#3b6fb5', Normal: '#783ab2', Hard: '#e67b4c' }[@name[/_(Easy|Normal|Hard)$/, 1]&.to_sym] || '#7f7f7f'
		end

		def to_sunniesnow bps
			result = Sunniesnow::Chart.new
			result.difficulty_name = difficulty_name
			result.difficulty_color = difficulty_color
			result.title = @music_name
			result.events.concat @notes.values.map { _1.to_sunniesnow bps }
			result.events.concat @guide_lines.flat_map { _1.to_sunniesnow bps }
			result
		end
	end

	def convert_to_chart input, bpm: nil, title: nil, artist: '', charter: 'Aethergame & sunniesnow-convert', difficulty: 0
		chart = TanbeatData.new JSON.parse input, symbolize_names: true
		raise 'Unknown bpm' unless bpm ||= chart.bpm
		result = chart.to_sunniesnow bpm.to_f / 60.0
		result.title = title if title
		result.artist = artist
		result.charter = charter
		result.difficulty = difficulty.to_s
		result
	end
end
