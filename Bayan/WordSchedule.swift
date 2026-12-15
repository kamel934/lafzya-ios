import Foundation
import FSRS

// Port Swift des équations d'inférence de fsrs-rs 7.0.0 (BSD-3-Clause).
// Voir Vendor/FSRS7-LICENSE. Les délais de présentation sont distincts du modèle.
struct WordSchedule {
    static let weights: [Double] = [
        0.1104,2.2395,3.9221,11.7841,6.1686,0.6457,3.6807,1.9795,0,1.3826,0.7024,0.5999,
        0.8146,0.6398,1,1.3207,0.6707,3.8668,0.4416,0.0934,1.8631,0.6162,1.0869,0.1567,
        0.0801,0.2421,0.9464,0.1433,0.7145,0,0.5667,0.3734,0.5333,0.3048
    ]
    var slow, fast, difficulty: Double

    static func initial(_ grade: Grade) -> Self {
        let w = weights, i = grade.rawValue - 1
        return Self(slow:w[i],fast:0.8*w[i],difficulty:max(1,w[4]-exp(w[5]*Double(i))+1))
    }

    private func fastRecall(_ days: Double) -> Double {
        let w = Self.weights
        let exponent = -min(0.95,max(0.01,w[23]*pow(fast,w[33]-0.3)))
        return pow(1 + expm1(min(60,log(w[25])/exponent))*days/fast,exponent)
    }

    func recall(_ days: Double) -> Double {
        let w = Self.weights
        let scale = exp((difficulty-5)*(w[32]-0.3))
        let second = pow(1 + (pow(w[26],-1/w[24])-1)*scale*days/slow,-w[24])
        let a = w[27]*pow(fast,-w[29])
        let b = w[28]*pow(slow,w[30])*exp((difficulty-5)*(w[31]-0.5))
        return 0.00001 + 0.99998*(a*fastRecall(days)+b*second)/(a+b)
    }

    func reviewed(_ grade: Grade, days: Double) -> Self {
        let w = Self.weights
        let r = recall(days)
        func update(_ s: Double, _ r: Double, _ i: Int) -> Double {
            let fail = w[i+3]*(pow(s+1,w[i+4])-1)*exp((1-r)*w[i+5])
            let multiplier = grade == .hard ? w[i+6] : grade == .easy ? w[i+7] : 1
            let gain = exp(w[i]-1.5)*(11-difficulty)*pow(s,-w[i+1])*expm1((1-r)*w[i+2])*multiplier
            let next = grade == .again ? min(s,fail) : s*(1+gain)
            return min(36500,max(0.0001,next))
        }
        let s = update(slow,r,7), f = update(fast,fastRecall(days),15)
        let change = -w[6]*Double(grade.rawValue-3)*(grade == .again ? r+0.1 : 1)
        let d = 0.01*(w[4]-exp(w[5]*3)+1)+0.99*(difficulty+(10-difficulty)*change/9)
        return Self(slow:s,fast:max(0.0001,grade == .again ? min(f,s*0.8) : f),difficulty:min(10,max(1,d)))
    }

    var interval: Double {
        var low = 1.0/86400, high = 36500.0
        for _ in 0..<48 {
            let mid = (low+high)/2
            if recall(mid) > 0.9 { low = mid } else { high = mid }
        }
        return high
    }

    static func next(_ prior: Card?, fast: Double?, grade: Grade, now: Date) -> (card:Card,fast:Double) {
        var card = prior ?? FSRSDefaults().createEmptyCard(now:now)
        let model: Self
        if let date = card.lastReview, card.stability > 0 {
            let current = Self(slow:card.stability,fast:fast ?? max(0.0001,0.8*card.stability),difficulty:card.difficulty)
            model = current.reviewed(grade,days:max(0,now.timeIntervalSince(date)/86400))
        } else { model = initial(grade) }
        card.stability = model.slow
        card.difficulty = model.difficulty
        card.lastReview = now
        card.reps += 1
        let seconds = grade == .again ? 60 : max(120,model.interval*86400)
        card.due = now.addingTimeInterval(seconds)
        return (card,model.fast)
    }
}
