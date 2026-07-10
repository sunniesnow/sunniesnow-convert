class Sunniesnow::Convert::CircleOfSparks < Sunniesnow::Convert::Converter

	class Chart
		class BpmList
			def initialize offset, input
				@items = input.split(?,).map do |text|
					bpm, beat = text.split ?:
					{bps: bpm.to_f / 60, beat: beat.to_f}
				end
				@items.sort_by! { _1[:beat] }
				@offset = offset
				@items.first[:time] = @offset
				@items.each_cons 2 do |item1, item2|
					item2[:time] = item1[:time] + (item2[:beat] - item1[:beat]) / item1[:bps]
				end if @items.length > 1
				@items.reverse!
			end

			def time_at beat
				item = @items.bsearch { _1[:beat] <= beat }
				item[:time] + (beat - item[:beat]) / item[:bps]
			end
		end

		class Note
			attr_reader :type, :beat, :x, :y, :duration_beats, :angle
			def initialize input
				type, beat, x, y, _, arg1, arg2 = input.split ?;
				@type = %i[tap hold drag tap][type.to_i] # type = 3 is breaker note
				@beat = beat.to_f
				@x = x.to_f * 12.5
				@y = y.to_f * 12.5
				@duration_beats = arg1.to_f if @type == :hold
				@angle = [2, 6, 4, 0, 3, 1, 5, 7][arg2.to_i - 1] * Math::PI/4 if @type == :drag
			end
		end

		attr_reader :difficulty_name, :difficulty_color, :notes

		def initialize input
			lines = input.lines chomp: true
			diff_id, offset = lines[0].split ?;
			@difficulty_name = %w[Normal Hard Master][diff_id.to_i]
			@difficulty_color = %w[#60de9b #e2b463 #e23b65][diff_id.to_i]
			@bpm_list = BpmList.new offset.to_f, lines[1]
			@notes = lines[2..].map { Note.new _1 }
		end

		def time_at beat
			@bpm_list.time_at beat
		end
	end

	def convert_to_chart input, title: '', artist: '', charter: 'WizDream & sunniesnow-convert', difficulty: 0
		chart = Chart.new input
		result = ::Sunniesnow::Chart.new
		result.title = title
		result.artist = artist
		result.charter = charter
		result.difficulty_name = chart.difficulty_name
		result.difficulty = difficulty.to_s
		result.difficulty_color = chart.difficulty_color
		chart.notes.each do |note|
			time = chart.time_at note.beat
			event = ::Sunniesnow::Chart::Event.new chart.time_at(note.beat), note.type
			event[:x] = note.x
			event[:y] = note.y
			event[:duration] = chart.time_at(note.beat + note.duration_beats) - time if note.type == :hold
			result.events.push event
		end
		result
	end
end
